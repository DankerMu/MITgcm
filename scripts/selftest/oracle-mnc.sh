# shellcheck shell=bash disable=SC2154  # shared job and task fixtures
# Exercise the actual build rules and the comparator. Only the model and MPI
# library are stand-ins. No MPI installation is needed on the editing host.
mnc_fixture="$job_root/mnc-fixture"
mkdir "$mnc_fixture" || exit 1
cat > "$mnc_fixture/build" <<'SH'
#!/bin/bash
set -eu
root=$PWD
cd "$1"
if [[ $root = */"$MNC_ROLE"/* ]]; then fault=$MNC_FAULT; else fault=; fi
case "$fault" in
  no-units) rm PACKAGES_CONFIG.h; cd ..; rmdir "$1"; exit 0 ;;
  linked-units) rm PACKAGES_CONFIG.h; cd ..; rmdir "$1"; ln -s code "$1"; exit 0 ;;
  bare) unset MAKEFILES ;;
  other-mode)
    if [ -n "${MAKEFILES:-}" ] && grep -q 'mnc_readparms\.' "$MAKEFILES"; then exit 1; fi
    touch mnc_readparms.F; exit 0 ;;
esac
echo '#define ALLOW_MNC' > PACKAGES_CONFIG.h
case "$fault" in
  no-config) rm PACKAGES_CONFIG.h ;;
  config-dir) rm PACKAGES_CONFIG.h; mkdir PACKAGES_CONFIG.h ;;
  empty-config) : > PACKAGES_CONFIG.h ;;
  linked-config) mv PACKAGES_CONFIG.h config; ln -s config PACKAGES_CONFIG.h ;;
  no-source) exit 0 ;;
esac
cp "${JOB_MNC_TEST%/*}"/*.[Fh] .
mkdir mpi
if [ "$fault" != missing-mpif ]; then cp "${JOB_MNC_TEST%/*}/mpi/mpif.h" mpi/; fi
if [ "$fault" = single-disk ]; then echo '#define SINGLE_DISK_IO' >> MNC_OPTIONS.h; fi
if [ "$fault" = no-mpi ]; then echo '#undef ALLOW_USE_MPI' >> MNC_OPTIONS.h; fi
if [ "$fault" = missing ]; then exit 0; fi
suffix=f
if [ -f mnc_readparms.f ] || [ "$fault" = alternate ]; then suffix=for; fi
"$MNC_MAKE" -f "${JOB_MNC_TEST%/*}/rules" suffix="$suffix"
"$MNC_COMPILER" -fopenmp -fimplicit-none -o "$root/directory-test" "mnc_readparms.$suffix" model."$suffix"
src=mnc_readparms.$suffix
case "$fault" in
  link) mv "$src" source; ln -s source "$src" ;;
  lost) rm "$src" ;;
  *:*) sed "${fault#*:}" "$src" > unit && mv unit "$src" ;;
esac
SH
chmod +x "$mnc_fixture/build"
cat > "$mnc_fixture/rules" <<'MAKE'
DEFINES = -DALLOW_USE_MPI
# Match genmake2's stdin pipeline and the optfile's external include paths.
# Supplying -I. here would hide missing includes from the out-of-tree .inc.
INCLUDES = -Impi
all: mnc_readparms.$(suffix) model.$(suffix)
%.$(suffix): %.F
	cat $< | cpp -traditional -P $(DEFINES) $(INCLUDES) | cat > $@
MAKE
touch "$mnc_fixture"/{SIZE,MNC_OPTIONS,MNC_COMMON,MNC_PARAMS,PARAMS}.h
cat > "$mnc_fixture/EEPARAMS.h" <<'F'
      INTEGER myProcId, numberOfProcs
      CHARACTER*32 mnc_out_path, action
      LOGICAL useMNC, mnc_use_outdir, mnc_outdir_num, mnc_outdir_date
      COMMON /ranks/ myProcId,numberOfProcs,useMNC,mnc_use_outdir,
     & mnc_outdir_num,mnc_outdir_date,mnc_out_path,action
C$OMP THREADPRIVATE(/ranks/)
F
mkdir "$mnc_fixture/mpi" || exit 1
cat > "$mnc_fixture/mpi/mpif.h" <<'F'
      INTEGER MPI_SUCCESS
      PARAMETER (MPI_SUCCESS=0)
F
cat > "$mnc_fixture/EESUPPORT.h" <<'F'
#include "mpif.h"
      INTEGER MPI_COMM_MODEL
      PARAMETER (MPI_COMM_MODEL=77)
F
cat > "$mnc_fixture/model.F" <<'F'
      PROGRAM DIRECTORY_TEST
      USE omp_lib
#include "EEPARAMS.h"
      INTEGER n
      CHARACTER*32 mode
      CALL GET_ENVIRONMENT_VARIABLE('MNC_ACTION',mode)
      n=4
      IF (mode.EQ.'one') n=1
      CALL EXECUTE_COMMAND_LINE('mkdir tiles_0001 tiles_0003')
C$OMP PARALLEL NUM_THREADS(n)
      myProcId=OMP_GET_THREAD_NUM()
      numberOfProcs=OMP_GET_NUM_THREADS()
      IF (numberOfProcs.NE.n) STOP 4
      action=mode
      mnc_out_path='unused/'
      mnc_use_outdir=.TRUE.
      mnc_outdir_num=.TRUE.
      IF (myProcId.EQ.0.AND.mode.EQ.'late') CALL SLEEP(1)
      CALL MNC_READPARMS(1)
C$OMP END PARALLEL
      END
      SUBROUTINE MPI_BARRIER(comm,rc)
#include "EEPARAMS.h"
      INTEGER comm,rc
      IF (comm.NE.77) STOP 2
C$OMP BARRIER
      rc=0
      IF (action.EQ.'barrier-error') rc=19
      END
      SUBROUTINE MPI_ABORT(comm,code,rc)
      INTEGER comm,code,rc
      IF (comm.NE.77.OR.code.EQ.0) STOP 7
      STOP 9
      END
F
cat > "$mnc_fixture/mnc_readparms.F" <<'F'
#include "MNC_OPTIONS.h"
      SUBROUTINE MNC_READPARMS( myThid )
#include "EEPARAMS.h"
      INTEGER myThid,i
      LOGICAL occupied
      IF (myThid.NE.1) STOP 3
      useMNC=action.NE.'off'
      IF (.NOT.useMNC) RETURN
      mnc_use_outdir=action.NE.'no-directory'
      mnc_outdir_date=INDEX(action,'date').EQ.1
      mnc_outdir_num=.NOT.mnc_outdir_date.AND.action.NE.'plain'
      IF (action.EQ.'skip'.AND.myProcId.EQ.2) mnc_use_outdir=.FALSE.
      IF (.NOT.mnc_use_outdir) RETURN
      IF (.NOT.(mnc_outdir_num.OR.mnc_outdir_date)) RETURN
C$OMP CRITICAL
      DO i=1,99
       IF (action.EQ.'shift'.AND.i.EQ.2) CYCLE
       WRITE(mnc_out_path,'(A,I4.4,A)') 'tiles_',i,'/'
       INQUIRE(FILE=mnc_out_path,EXIST=occupied)
       IF (.NOT.occupied) EXIT
      ENDDO
      IF (action.NE.'creation-error'.AND.action.NE.'date-error') THEN
       CALL EXECUTE_COMMAND_LINE('mkdir '//TRIM(mnc_out_path))
       OPEN(44,FILE=TRIM(mnc_out_path)//'owner',STATUS='NEW')
       WRITE(44,'(I1)') myProcId+MERGE(1,0,action.EQ.'changed')
       CLOSE(44)
      ENDIF
C$OMP END CRITICAL
      END
F
mnc_job() {
  local -x JOB_MNC_TEST="$mnc_fixture/build" MNC_FAULT=$1 MNC_ROLE=$2 MNC_ACTION=$3
  local -x MNC_MAKE MNC_COMPILER
  MNC_MAKE=$(command -v make) MNC_COMPILER=$(command -v gfortran)
  if [ "$4" = batch ]; then
    task_kind=hybrid task_expect "MNC rank assignment reused" 0 "$5" "$5" "PASS PASS" "ref cand"
    return
  fi
  job_runmode=${6:-mpi} submit_job "$job_dir" exp1 "$4" "$5" fixture_a 2 compare ""
}
mnc_owners() {
  local path file
  for path in "$job_dir/cache/$1"/*/exp1/input/mpi/tiles_*; do
    file="$path/owner"
    if [ -f "$file" ]; then echo "${path##*/} $(cat "$file")"; fi
  done
}
printf 'exp1\t%s\tmpi\n' 3 4 > "$task_list"
mnc_job "" cand on batch "$hybrid_task"
fresh_job mnc
mnc_expected='tiles_0002 0
tiles_0004 1
tiles_0005 2
tiles_0006 3'
expect_job "MNC reversed arrival" 0 PASS "files=32" "ref cand" "" mnc_job "" cand late "$job_pin" "$job_same"
expect_accept "MNC first free directory by rank" test "$(mnc_owners "$job_pin")" = "$mnc_expected"
expect_accept "MNC order in MPI fingerprint" grep -Fxq 'MNC directories: rank order' "$job_dir/cache/$job_pin"/*/fingerprint
expect_job "MNC forced include resolves local and MPI headers" 0 PASS "files=32" cand "is cached" \
  mnc_job alternate cand on "$job_pin" "$job_same"
expect_job "MNC hybrid cached" 0 PASS "build=hybrid files=32" cand "is cached" \
  mnc_job alternate cand date "$job_pin" "$hybrid_cpp"
expect_job "MNC original paths required" 1 FAIL "differs from pin" cand "tiles_0002/owner  file missing" \
  mnc_job "" cand shift "$job_pin" "$job_same"
expect_job "MNC original bytes required" 1 FAIL "differs from pin" cand "tiles_0002/owner  file differs byte-for-byte" \
  mnc_job "" cand changed "$job_pin" "$job_same"
for edit in 'entry:/SUBROUTINE MNC_READPARMS/d' 'body:/SUBROUTINE MNC_LOCAL_READPARMS/d' \
    'delegate:/CALL MNC_LOCAL_READPARMS/d' 'synchronization:/CALL MPI_BARRIER/d'; do
  expect_job "MNC missing ${edit%%:*}" 1 FAIL "cannot verify MNC" cand "!compare:" \
    mnc_job "$edit" cand on "$job_pin" "$job_same"
done
for option in 'one 29' 'off 28' 'no-directory 28' 'plain 28' 'skip 31'; do
  fresh_job "mnc-${option% *}"
  expect_job "MNC ${option% *}" 0 PASS "files=${option#* }" "ref cand" "" \
    mnc_job "" cand "${option% *}" "$job_pin" "$job_same"
done
fresh_job mnc-single
expect_job "MNC not injected for single" 0 PASS "files=4" "ref cand" "" mnc_job other-mode cand off "$job_pin" "$job_same" single
expect_exact "MNC single fingerprint unchanged" 1 "" grep -F 'MNC directories:' "$job_dir/cache/$job_pin"/*/fingerprint
for bad in bare missing link lost no-config config-dir empty-config linked-config no-source missing-mpif \
    single-disk no-mpi barrier-error creation-error date-error; do
  fresh_job "mnc-$bad"
  cause="cannot verify MNC"
  if [ "$bad" = missing-mpif ]; then cause="build failed"; fi
  if [[ $bad = *-error ]]; then cause="exit 13"; fi
  mnc_action=on
  if [[ $bad = *-error ]]; then mnc_action=$bad; fi
  expect_job "MNC $bad reference" 2 ERROR "reference build or run failed" ref "$cause
!compare:" mnc_job "$bad" ref "$mnc_action" "$job_pin" "$job_same"
  expect_accept "MNC $bad not cached" test ! -d "$job_dir/cache/$job_pin"
  if [[ $bad = *-error ]]; then
    expect_job "MNC $bad prepare" 0 PASS "files=32" "ref cand" "" mnc_job "" cand on "$job_pin" "$job_same"
    mnc_builds=cand
  else
    mnc_builds="ref cand"
  fi
  expect_job "MNC $bad candidate" 1 FAIL "candidate build or run failed" "$mnc_builds" "$cause
!compare:" mnc_job "$bad" cand "$mnc_action" "$job_pin" "$job_same"
done
for bad in no-units linked-units bare; do
  expect_job "MNC hybrid $bad" 1 FAIL "cannot verify MNC" cand "!compare:" mnc_job "$bad" cand on "$job_pin" "$hybrid_cpp"
done
