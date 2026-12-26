# shellcheck shell=bash disable=SC2154  # shared job, MNC and task fixtures
# Standalone stand-ins for the statistics producer and NetCDF writer.
# Execute the same target-specific preprocessing as the actual build.
region_fixture="$job_root/regions"
mkdir "$region_fixture" || exit 1
cat > "$region_fixture/build" <<'SH'
#!/bin/bash
set -eu
root=$PWD
cd "$1"
fault=""
if [ "$REGION_ROLE" = both ] || [[ $root = */"$REGION_ROLE"/* ]]; then fault=$REGION_FAULT; fi
case "$fault" in
  bare) unset MAKEFILES ;;
  missing) rm PACKAGES_CONFIG.h; exit 0 ;;
  linked) mv PACKAGES_CONFIG.h config; ln -s config PACKAGES_CONFIG.h; exit 0 ;;
  empty) : > PACKAGES_CONFIG.h; exit 0 ;;
esac
if [ "$fault" != off ]; then echo '#define ALLOW_MNC' > PACKAGES_CONFIG.h; fi
echo '#define ALLOW_DIAGNOSTICS' >> PACKAGES_CONFIG.h
if [ "$fault" = absent ]; then exit 0; fi
cp "${JOB_REGION_TEST%/*}"/*.[Fh] .
suffix=f
if [ -f diagstats_mnc_out.f ] || [ "$fault" = alternate ]; then suffix=for; fi
if [ "$fault" != basic ]; then echo '#define ALLOW_FIZHI' >> DIAG_OPTIONS.h; fi
if [ "$fault" = zero ]; then sed -i.bak 's/nRegions=2/nRegions=0/' DIAGNOSTICS_SIZE.h; fi
"$REGION_MAKE" -f "${JOB_REGION_TEST%/*}/rules" suffix="$suffix"
src=diagstats_mnc_out.$suffix
if [ "$fault" = off ] && grep -q 'MNC_WRITE_STATS' "$src"; then exit 2; fi
"$REGION_COMPILER" -fcheck=all -fimplicit-none -o "$root/region-test" "$src" driver."$suffix"
case "$fault" in
  link) mv "$src" source; ln -s source "$src" ;;
  lost) rm "$src" ;;
  *:*) sed "${fault#*:}" "$src" > edited && mv edited "$src" ;;
esac
SH
chmod +x "$region_fixture/build"
cat > "$region_fixture/rules" <<'MAKE'
all: diagstats_mnc_out.$(suffix) driver.$(suffix)
%.$(suffix): %.F
	cat $< | cpp -traditional -P $(DEFINES) | cat > $@
MAKE
touch "$region_fixture"/{SIZE,GRID,EESUPPORT}.h
cat > "$region_fixture/DIAG_OPTIONS.h" <<'F'
#include "PACKAGES_CONFIG.h"
#define _RL REAL*8
F
cat > "$region_fixture/EEPARAMS.h" <<'F'
      _RL UNSET_RL
      PARAMETER (UNSET_RL=314159.D0)
F
cat > "$region_fixture/PARAMS.h" <<'F'
      LOGICAL useFIZHI
      COMMON /mode/ useFIZHI
F
cat > "$region_fixture/DIAGNOSTICS_SIZE.h" <<'F'
      INTEGER nRegions, nStats
      PARAMETER (nRegions=2,nStats=4)
F
cat > "$region_fixture/DIAGNOSTICS.h" <<'F'
      INTEGER diagSt_region(0:nRegions,4), calls
      COMMON /mask/ diagSt_region, calls
      INTEGER*8 original(0:nStats,0:2,0:nRegions)
      COMMON /saved/ original
F
cat > "$region_fixture/driver.F" <<'F'
#include "DIAG_OPTIONS.h"
      PROGRAM TEST_REGIONS
#include "PARAMS.h"
#include "DIAGNOSTICS_SIZE.h"
#include "DIAGNOSTICS.h"
      _RL x(0:nStats,0:2,0:nRegions)
      INTEGER j, n, t, k, s
      calls=0
      DO j=0,nRegions
       diagSt_region(j,1)=2*MOD(j+1,2)
       diagSt_region(j,2)=MOD(j,2)
       diagSt_region(j,3)=1
       diagSt_region(j,4)=0
      ENDDO
      DO t=1,2
       DO j=0,nRegions
        DO k=0,2
         DO s=0,nStats
          x(s,k,j)=1000*t+100*j+10*k+s
         ENDDO
        ENDDO
        x(0,0,j)=-0.D0
        x(4,2,j)=TRANSFER(INT(Z'7FF8000000000042',8),0.D0)
       ENDDO
       original=RESHAPE(TRANSFER(x,0_8,SIZE(x)),SHAPE(x))
       DO n=1,4
        useFIZHI=n.EQ.2
        CALL DIAGSTATS_MNC_OUT(x,2,5,6,n,1.25D0,t,1)
        IF (ANY(TRANSFER(x,0_8,SIZE(x)).NE.
     &           TRANSFER(original,0_8,SIZE(x)))) STOP 10
       ENDDO
      ENDDO
#ifdef ALLOW_MNC
      IF (calls.NE.8) STOP 11
      OPEN(25,FILE='regions.log',STATUS='NEW')
      WRITE(25,*) calls
      CLOSE(25)
#else
      IF (calls.NE.0) STOP 12
#endif
      END
#ifdef ALLOW_FIZHI
      REAL*8 FUNCTION getcon(key)
      CHARACTER*(*) key
      IF (key.NE.'UNDEF') STOP 13
      getcon=-56.D0
      END
#endif
F
cat > "$region_fixture/diagstats_mnc_out.F" <<'F'
#include "DIAG_OPTIONS.h"
      SUBROUTINE DIAGSTATS_MNC_OUT(
     & x,nlev,nd,mid,list,tm,it,id)
#include "PARAMS.h"
#include "DIAGNOSTICS_SIZE.h"
#include "DIAGNOSTICS.h"
      INTEGER nlev,nd,mid,list,it,id,j,k,s
      _RL tm,x(0:nStats,0:nlev,0:nRegions),marker
      LOGICAL keep
#ifdef ALLOW_MNC
      IF (nd.NE.5.OR.mid.NE.6.OR.id.NE.1.OR.nlev.NE.2) STOP 14
      IF (tm.NE.1.25D0.OR.calls.NE.4*(it-1)+list-1) STOP 15
      calls=calls+1
      marker=314159.D0
#ifdef ALLOW_FIZHI
      IF (list.EQ.2) marker=-56.D0
#endif
      DO j=0,nRegions
       keep=list.EQ.3.OR.(list.EQ.1.AND.j.NE.1)
     &               .OR.(list.EQ.2.AND.j.EQ.1)
       DO k=0,nlev
        DO s=0,nStats
         IF (keep) THEN
          IF (TRANSFER(x(s,k,j),0_8).NE.original(s,k,j)) STOP 16
         ELSE
          IF (TRANSFER(x(s,k,j),0_8).NE.TRANSFER(marker,0_8))
     &        STOP 17
         ENDIF
        ENDDO
       ENDDO
      ENDDO
#endif
      END
F
region_job() {
  local -x JOB_REGION_TEST="$region_fixture/build" REGION_ROLE=$1 REGION_FAULT=$2
  local -x REGION_MAKE REGION_COMPILER
  REGION_MAKE=$(command -v make) REGION_COMPILER=$(command -v gfortran)
  case "$3" in
    mpi) mnc_job "" cand off "$job_pin" "$4" ;;
    batch) task_kind=hybrid task_expect "regions reused" 0 "$4" "$4" "PASS PASS" "ref cand" ;;
    *) run_job compare "$4" ;;
  esac
}
fresh_job region-task
job_runmode=mpi prepare_job "$job_dir" exp1 "$task_pin" "$task_pin" || exit 1
task_batch="$job_dir/batch"
mv "$job_out" "$task_batch" || exit 1
task_list="$task_batch/3.tsv" task_jobs="$job_dir/jobs"
printf 'exp1\t%s\tsingle\n' 5 6 > "$task_list"
region_job cand basic batch "$hybrid_task"
expect_accept "regions second input written" grep -Fq 'build=hybrid files=5' "$task_jobs/exp1/6/single/$hybrid_task/verdict"
fresh_job statistics
expect_job "regions across lists and times" 0 PASS "files=5" "ref cand" "build=pure" region_job cand basic single "$job_same"
expect_job "regions in hybrid build" 0 PASS "files=5" cand "is cached" region_job cand alternate single "$hybrid_cpp"
expect_job "regions MPI and hybrid" 0 PASS "files=29" "ref cand" "build=hybrid" region_job cand "" mpi "$hybrid_cpp"
expect_job "regions MPI warm" 0 PASS "files=29" cand "is cached" region_job cand basic mpi "$job_same"
for region_mode in single mpi; do
  expect_accept "regions $region_mode reference fingerprint" grep -Fxq 'NetCDF statistics: unselected regions undefined' \
    "$job_dir/cache/$job_pin"/*/exp1/input/"$region_mode"/../../../fingerprint
done
expect_job "regions global only" 0 PASS "files=5" cand "" region_job cand zero single "$job_same"
for fault in bare missing empty linked absent lost link 'wrapper:/SUBROUTINE DIAGSTATS_MNC_OUT/d' \
    'delegate:/CALL MNC_WRITE_STATS/d' 'writer:/SUBROUTINE MNC_WRITE_STATS/d'; do
  expect_job "regions bad $fault" 1 FAIL "cannot verify MNC" cand "!compare:" region_job cand "$fault" single "$job_same"
done
expect_job "regions hybrid disabled rule" 1 FAIL "cannot verify MNC" cand "!compare:" region_job cand bare single "$hybrid_cpp"
expect_job "regions MPI disabled rule" 1 FAIL "cannot verify MNC" cand "!compare:" region_job cand absent mpi "$hybrid_cpp"
fresh_job region-bad-ref
expect_job "regions bad reference" 2 ERROR "cannot verify MNC" ref "!compare:" region_job ref lost single "$job_same"
expect_accept "regions bad reference not cached" test ! -d "$job_dir/cache/$job_pin"
fresh_job region-off
expect_job "regions without MNC" 0 PASS "files=4" "ref cand" "" region_job both off single "$job_same"
candidate_job region-link input/prepare_run '#!/bin/sh' 'ln -s "$JOB_BUILDS.safe" ../../../../cand.stats'
region_link=$job_sha
job_git checkout --quiet pin
fresh_job region-link
echo untouched > "$JOB_BUILDS.safe"
expect_job "regions occupied include" 1 FAIL "cannot prepare MNC rules" ref "!compare:" \
  submit_job "$job_dir" exp1 "$region_link" "$job_same" fixture_a 2 compare ""
expect_exact "regions no write through a link" 0 "==untouched" cat "$JOB_BUILDS.safe"
