# shellcheck shell=bash disable=SC2154  # shared job fixture
# Stub only the candidate recipe and nm. The model, option checks, scheduler
# and comparator remain the ones used by the other oracle fixture cases.
cat > "$job_root/recipe" <<'RECIPE'
#!/bin/bash
set -eu
[[ $PWD = */cand/verification/*/build* ]] || exit 90
echo cand >> "$JOB_BUILDS"
printf '%s %s %s\n' "${PWD##*/}" "$#" "$*" >> "$JOB_BUILDS.recipe"
case "${HYBRID_FAULT-}" in
  empty-failure) exit 3 ;;
  no-log) ;;
  empty) : > genmake.out ;;
  linked-log) ln -s "$JOB_MODEL" genmake.out ;;
  failed) { echo outside-tail; printf 'probe %s\n' {1..16}; echo 'generator on login7'; } > genmake.out ;;
  disabled*) echo 'Due to this failure, the "profiles" package is now DISABLED.' > genmake.out ;;
  *) echo configured > genmake.out ;;
esac
case "${HYBRID_FAULT-}" in
  failed|disabled-failed) exit 5 ;;
  no-exe) exit 0 ;;
  directory) mkdir mitgcmuv ;;
  linked-exe) ln -s "$JOB_MODEL" mitgcmuv ;;
  *) cp "$JOB_MODEL" mitgcmuv ;;
esac
if [ "${HYBRID_FAULT-}" = nonexec ]; then chmod -x mitgcmuv; fi
case " $* " in
  *' -mpi '*)
    touch mpi-build
    if [ "${PWD##*/}" = build ]; then
      mkdir "$PWD.hybrid"
      echo '#undef ALLOW_MNC' > "$PWD.hybrid/PACKAGES_CONFIG.h"
      if [ -n "${JOB_MNC_TEST:-}" ]; then "$JOB_MNC_TEST" "$PWD.hybrid"; fi
    fi ;;
  *' -omp '*)
    test -f "$MAKEFILES" && test -f "${MAKEFILES%.mk}.inc" || exit 4
    if [ "${HYBRID_FAULT-}" = no-units ]; then exit 0; fi
    if [ "${HYBRID_FAULT-}" = linked-units ]; then ln -s code "$PWD.hybrid"; exit 0; fi
    mkdir "$PWD.hybrid"
    if [ "${HYBRID_FAULT-}" = unordered ]; then touch "$PWD.hybrid/lsr.F"; fi ;;
  *)
    mkdir "$PWD.hybrid"
    echo '#undef ALLOW_MNC' > "$PWD.hybrid/PACKAGES_CONFIG.h" ;;
esac
if [ -n "${JOB_REGION_TEST:-}" ]; then "$JOB_REGION_TEST" "$PWD.hybrid"; fi
RECIPE
cat > "$job_tools/nm" <<'NM'
#!/bin/sh
[ "$1" = --defined-only ] || exit 1
case "$2" in */ref/*|*/build_cpl/*) exit 1 ;; esac
case "${HYBRID_FAULT-}" in
  absent) exit 0 ;;
  invalid) echo 'invalid T mitgcm_cxx_driver_'; exit 0 ;;
  malformed) echo '00100 T mitgcm_cxx_driver_ extra'; exit 0 ;;
  weak) echo '00100 W mitgcm_cxx_driver_'; exit 0 ;;
  undefined) echo '         U mitgcm_cxx_driver_'; exit 0 ;;
  data) echo '00100 D mitgcm_cxx_driver_'; exit 0 ;;
  partial) echo '00100 T mitgcm_cxx_driver_extra'; exit 0 ;;
  build_ocn|build_atm) case "$2" in */"$HYBRID_FAULT"/*) exit 0 ;; esac ;;
esac
echo "00100 T ${HYBRID_ENTRY-mitgcm_cxx_driver_}"
[ "${HYBRID_FAULT-}" != nm-error ]
NM
chmod +x "$job_tools/nm" "$job_root/recipe"
hybrid_tree() {
  mkdir -p "$job_source/cxx"/{test,src/dir,fortran}
  cp "$job_root/recipe" "$job_source/cxx/build-hybrid.sh"
}
job_git checkout --quiet mth
hybrid_tree
touch "$job_source/cxx/test/fixture.cpp" "$job_source/cxx/src/dir/notcpp" "$job_source/cxx/fortran/notes.F90.in"
commit_job hybrid-unused
hybrid_unused=$job_sha
for file in src/dir/driver.cpp fortran/main.F src/header.hpp fortran/glue.h src/wrong.f90 fortran/other.CC; do
  job_git checkout --quiet hybrid-unused
  mkdir -p "$job_source/cxx/${file%/*}"
  touch "$job_source/cxx/$file"
  commit_job "src-${file##*/}"
done
hybrid_cpp=$(job_git rev-parse src-driver.cpp)
job_git checkout --quiet src-driver.cpp
echo 'src/dir/driver.cpp export-ignore' > "$job_source/cxx/.gitattributes"
commit_job hybrid-hidden
job_git checkout --quiet src-driver.cpp
job_git mv cxx/build-hybrid.sh cxx/another.sh
commit_job hybrid-other
mkdir "$job_source/cxx/build-hybrid.sh" && touch "$job_source/cxx/build-hybrid.sh/file"
commit_job hybrid-directory
job_git checkout --quiet hybrid-other
ln -s another.sh "$job_source/cxx/build-hybrid.sh"
commit_job hybrid-link
job_git checkout --quiet src-driver.cpp
chmod -x "$job_source/cxx/build-hybrid.sh"
commit_job hybrid-inert
job_git checkout --quiet src-driver.cpp
mv "$job_source/cxx/src/dir/driver.cpp" "$job_source/cxx/src/dir/name"
ln -s name "$job_source/cxx/src/dir/driver.cpp"
commit_job hybrid-linked-source
job_git checkout --quiet src-driver.cpp
echo stale > "$job_exp/build/genmake.out"
cp "$JOB_MODEL" "$job_exp/build/mitgcmuv"
commit_job hybrid-stale
job_git checkout --quiet src-driver.cpp
mv "$job_exp/build" "$job_exp/other" && ln -s other "$job_exp/build"
commit_job hybrid-build-link
job_git checkout --quiet src-driver.cpp
mkdir "$job_exp/build/genmake.out" && touch "$job_exp/build/genmake.out/old"
commit_job hybrid-blocked
for base in task coupled; do
  job_git checkout --quiet "$base"
  hybrid_tree
  touch "$job_source/cxx/src/driver.cpp"
  commit_job "hybrid-$base"
done
hybrid_cpl=$job_sha
job_git checkout --quiet pin
fresh_job hybrid
expect_job "hybrid reference always pure" 0 ready "exp1/input/single" ref "" \
  submit_job "$job_dir" exp1 "$hybrid_cpp" "$hybrid_cpp" fixture_a 2 ref ""
HYBRID_FAULT=failed expect_job "test and recipe alone" 0 PASS "build=pure" "ref cand" "" run_job compare "$hybrid_unused"
: > "$JOB_BUILDS.recipe"
expect_job "hybrid cold" 0 PASS "build=hybrid files=4" "ref cand" "files identical" \
  submit_job "$job_dir" exp1 "$hybrid_unused" "$hybrid_cpp" fixture_b 2 compare "-ieee -devel"
job_runmode=mpi expect_job "hybrid mpi" 0 PASS "build=hybrid files=28" "ref cand" "" run_job compare "$hybrid_cpp"
expect_job "hybrid mth" 0 PASS "build=hybrid" "ref cand" "" mth_job input "$mth_pin" "$hybrid_cpp"
expect_job "hybrid coupled" 0 PASS "build=hybrid files=16" "ref ref ref cand cand cand" "" cpl_job "$cpl_pin" "$hybrid_cpl"
expect_accept "hybrid options and component order" test "$(cat "$JOB_BUILDS.recipe")" = \
"build 4 -mods=../code -of=../../../tools/build_options/fixture_b -ieee -devel
build 3 -mods=../mpi-mods ../code -of=../../../tools/build_options/fixture_a -mpi
build 4 -mods=../code -of=../../../tools/build_options/fixture_a -omp -ieee
build_ocn 2 -of=../../../tools/build_options/fixture_a -mpi
build_atm 2 -of=../../../tools/build_options/fixture_a -mpi"
for part in ocn atm; do
  builds="cand cand"; [ "$part" != atm ] || builds="$builds cand"
  HYBRID_FAULT=build_$part expect_job "hybrid missing $part entry" 1 FAIL "$part: missing entry symbol" \
    "$builds" "!compare:" cpl_job "$cpl_pin" "$hybrid_cpl"
done
for fault in unordered no-units linked-units; do
  HYBRID_FAULT=$fault expect_job "hybrid LSR $fault" 1 FAIL "cannot verify collective LSR" cand "!compare:" \
    mth_job input "$mth_pin" "$hybrid_cpp"
done
HYBRID_FAULT=weak expect_job "hybrid weak definition" 0 PASS "build=hybrid" cand "" run_job compare "$hybrid_cpp"
hybrid_failure() {
  local -x HYBRID_FAULT=$1 JOB_HYBRID_TRACE="$job_root/unexpected-run"
  expect_job "hybrid $1 ${3:-}" 1 FAIL "$2" "${4-cand}" "build=hybrid files=0
!PROGRAM MAIN: Execution ended Normally
!tail:
!compare:" run_job compare "$(job_git rev-parse "${3:-src-driver.cpp}")"
}
for fault in other link inert directory; do hybrid_failure "$fault" "missing hybrid recipe" "hybrid-$fault" ""; done
hybrid_failure hidden "missing hybrid source" hybrid-hidden ""
hybrid_failure linked-source "missing hybrid source" hybrid-linked-source ""
for fault in build-link blocked; do hybrid_failure "$fault" "cannot clear hybrid build" "hybrid-$fault" ""; done
for fault in disabled disabled-failed; do hybrid_failure "$fault" 'genmake2 disabled packages: profiles'; done
for fault in failed empty-failure; do hybrid_failure "$fault" 'recipe failed'; done
for fault in empty no-log linked-log; do hybrid_failure "$fault" 'cannot read genmake.out' hybrid-stale; done
for fault in absent invalid malformed undefined data partial nm-error no-exe linked-exe nonexec directory; do
  hybrid_failure "$fault" 'missing entry symbol mitgcm_cxx_driver_' hybrid-stale
done
for file in main.F header.hpp glue.h wrong.f90 other.CC; do
  hybrid_failure absent 'missing entry symbol' "src-$file"
done
expect_accept "rejected hybrids never ran" test ! -e "$job_root/unexpected-run"
