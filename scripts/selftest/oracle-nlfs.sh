# shellcheck shell=bash disable=SC2154  # shared job and sweep task fixtures
# Use just the two real grid headers. The stub compiler and model never
# build or execute MITgcm. Construct the expectation from the serial grid.
nlfs_exp=adjustment.cs-32x32x1
nlfs_dir="$job_source/verification/$nlfs_exp"
nlfs_grid="$repo_root/verification/$nlfs_exp/code"
job_git checkout --quiet mth
cp -R "$job_exp" "$nlfs_dir" || exit 1
cp "$nlfs_grid/SIZE.h_mpi" "$nlfs_dir/code/" || exit 1
sed 's/nSx =  48,/nSx =  12,/;s/nPx =   1,/nPx =   4,/' "$nlfs_grid/SIZE.h" > "$nlfs_dir/code/atmosphere"
mkdir "$nlfs_dir/input.nlfs"
cp "$nlfs_dir/input/eedata.mth" "$nlfs_dir/input.nlfs/"
cp -R "$nlfs_dir/input.nlfs" "$nlfs_dir/input.nlfs2"
rm "$nlfs_dir/input/data.exch2"
cat > "$nlfs_dir/input/prepare_run" <<'SH'
#!/bin/sh
set -e
if [ ! -f ../build/mpi-build ]; then
  test ! -e ../mpi-mods
  echo single > data.exch2
  exit 0
fi
# The real atmosphere has no data.exch2. Supply the fake model's sentinel
# only after verifying the original ocean blank-tile table was not linked.
if [ "${PWD##*/}" = run ]; then
  test "$(readlink data.exch2)" = ../input/data.exch2.mpi
else
  test ! -e data.exch2
  echo mpi > data.exch2
fi
for header in CPP_EEOPTIONS.h EXTRA.h; do
  test "$(readlink "../mpi-mods/$header")" = "../code/${header}_mpi"
done
if [ "${PWD##*/}" = tr_run.nlfs ] && [ -f ../code/atmosphere ]; then
  test ! -L ../mpi-mods/SIZE.h
  cmp ../mpi-mods/SIZE.h ../code/atmosphere
  cmp ../code/SIZE.h_mpi ../code/ocean
else
  test "$(readlink ../mpi-mods/SIZE.h)" = ../code/SIZE.h_mpi
fi
SH
chmod +x "$nlfs_dir/input/prepare_run"
cp "$nlfs_dir/code/SIZE.h_mpi" "$nlfs_dir/code/ocean"
cp -R "$nlfs_dir" "$nlfs_dir.alt"
rm "$nlfs_dir.alt/code/atmosphere"
commit_job nlfs
nlfs_pin=$job_sha
hybrid_tree
touch "$job_source/cxx/src/driver.cpp"
commit_job nlfs-hybrid
nlfs_hybrid=$job_sha

# Invalid inputs keep readable rank counts unless the file itself is absent.
nlfs_invalid=()
for change in 's/nSx =  11,/nSx =  10,/' '/nSx =  11,/d' '/nSx =  11,/p' \
    's/nSx =  11,/nSx =  11+0,/' 's/sNx =  16,/sNx =  17,/' 's/sNy =   8,/sNy =   7,/' \
    's/nSy =   1,/nSy =   2,/' 's/nPx =   4,/nPx =   2,/' 's/nPy =   1,/nPy =   2,/'; do
  job_git checkout --quiet nlfs
  sed "$change" "$nlfs_dir/code/ocean" > "$nlfs_dir/code/SIZE.h_mpi"
  commit_job "nlfs-invalid-${#nlfs_invalid[@]}"
  nlfs_invalid+=("$job_sha")
done
for change in hidden link occupied sidecar symlink ambiguous; do
  job_git checkout --quiet nlfs
  case "$change" in
    hidden) echo 'SIZE.h_mpi export-ignore' > "$nlfs_dir/code/.gitattributes" ;;
    link) mv "$nlfs_dir/build" "$nlfs_dir/other" && ln -s other "$nlfs_dir/build" ;;
    occupied) ln -s "$job_root/layout-safe" "$nlfs_dir/mpi-mods" ;;
    sidecar) mkdir "$nlfs_dir/code/OTHER_mpi" && touch "$nlfs_dir/code/OTHER_mpi/item" ;;
    # Keep all six valid dimensions so the missing-field check cannot mask this one.
    ambiguous) echo '     & nSx = 11+0,' >> "$nlfs_dir/code/SIZE.h_mpi" ;;
    symlink)
      # A symlink's blob can itself contain parseable rank assignments.
      target=$'     & nPx = 4,\n     & nPy = 1,'
      mv "$nlfs_dir/code/SIZE.h_mpi" "$nlfs_dir/code/$target"
      ln -s "$target" "$nlfs_dir/code/SIZE.h_mpi" ;;
  esac
  commit_job "nlfs-$change"
  nlfs_invalid+=("$job_sha")
done
job_git checkout --quiet nlfs
rm "$nlfs_dir/code/SIZE.h_mpi"
commit_job nlfs-absent
nlfs_absent=$job_sha
ln -s ocean "$nlfs_dir/code/SIZE.h_mpi"
commit_job nlfs-linked
nlfs_linked=$job_sha
job_git checkout --quiet pin

nlfs_job() {
  job_input=$1 job_runmode=${4:-mpi} submit_job "$job_dir" "${5:-$nlfs_exp}" "$2" "$3" fixture_a 2 "${6:-compare}" ""
}
fresh_job nlfs
mkdir "$job_root/layout-safe"
: > "$JOB_LAUNCHES"
expect_job "nlfs cold" 0 PASS 'files=21' "ref cand" "build=pure" nlfs_job nlfs "$nlfs_pin" "$nlfs_pin"
expect_accept "nlfs four ranks on both sides" test "$(paste -sd ' ' "$JOB_LAUNCHES")" = "4 4"
: > "$JOB_BUILDS.recipe"
expect_job "nlfs warm recipe" 0 PASS 'files=21' cand "build=hybrid
is cached" nlfs_job nlfs "$nlfs_pin" "$nlfs_hybrid"
expect_exact "nlfs recipe sees original MPI options" 0 \
  "==build 3 -mods=../mpi-mods ../code -of=../../../tools/build_options/fixture_a -mpi" cat "$JOB_BUILDS.recipe"
expect_job "nlfs warm preparation" 0 ready "$nlfs_exp/nlfs/mpi" "" "is cached" \
  nlfs_job nlfs "$nlfs_pin" "$nlfs_pin" mpi "$nlfs_exp" ref
expect_job "ocean original MPI grid" 0 PASS 'files=20' "ref cand" "" nlfs_job input "$nlfs_pin" "$nlfs_pin"
expect_exact "ocean fingerprint unchanged" 1 "" grep -F 'MPI layout:' "$job_dir/cache/$nlfs_pin"/*/"$nlfs_exp/input/mpi/../../../fingerprint"
expect_job "nlfs distinct input" 0 PASS 'files=21' "ref cand" "" nlfs_job nlfs2 "$nlfs_pin" "$nlfs_pin"
expect_job "nlfs distinct experiment" 0 PASS 'files=21' "ref cand" "" \
  nlfs_job nlfs "$nlfs_pin" "$nlfs_pin" mpi "$nlfs_exp.alt"
expect_accept "nlfs separate MPI cache" test "$(find "$job_dir/cache/$nlfs_pin" -name fingerprint | wc -l)" -eq 2
expect_accept "nlfs specific fingerprint" grep -Fxq 'MPI layout: nSx=12' "$job_dir/cache/$nlfs_pin"/*/"$nlfs_exp/nlfs/mpi/../../../fingerprint"
for nlfs_mode in single mth; do
  expect_job "nlfs $nlfs_mode" 0 PASS "files=5" "ref cand" "" nlfs_job nlfs "$nlfs_pin" "$nlfs_pin" "$nlfs_mode"
  expect_exact "nlfs $nlfs_mode fingerprint unchanged" 1 "" grep -F 'MPI layout:' \
    "$job_dir/cache/$nlfs_pin"/*/"$nlfs_exp/nlfs/$nlfs_mode/../../../fingerprint"
done
for nlfs_missing in "$nlfs_absent" "$nlfs_linked"; do
  expect_job "nlfs missing size" 2 ERROR 'SIZE.h_mpi' "" "!compare:" nlfs_job nlfs "$nlfs_pin" "$nlfs_missing"
done
for nlfs_bad in "${nlfs_invalid[@]}"; do
  expect_job "nlfs invalid candidate $nlfs_bad" 1 FAIL 'MPI layout' "" "!compare:" nlfs_job nlfs "$nlfs_pin" "$nlfs_bad"
done
expect_exact "nlfs never writes through a linked mods directory" 0 "==" find "$job_root/layout-safe" -mindepth 1
expect_job "nlfs invalid reference" 2 ERROR 'MPI layout' "" "!compare:" nlfs_job nlfs "${nlfs_invalid[0]}" "$nlfs_pin"
expect_accept "nlfs failed reference not cached" test ! -d "$job_dir/cache/${nlfs_invalid[0]}"

# Ensure a failed first layout never poisons successful builds of its sibling.
fresh_job nlfs-batch
job_runmode=mpi prepare_job "$job_dir" "$nlfs_exp" "$nlfs_pin" "$nlfs_pin" || exit 1
task_batch="$job_dir/batch"
mv "$job_out" "$task_batch" || exit 1
task_list="$task_batch/3.tsv"
task_jobs="$job_dir/jobs"
printf '%s\t%s\tmpi\n' "$nlfs_exp" input "$nlfs_exp" nlfs > "$task_list"
task_expect "nlfs isolated builds" 0 "$nlfs_pin" "$nlfs_pin" "PASS PASS" "ref cand ref cand"
printf '%s\t%s\tmpi\n' "$nlfs_exp" nlfs "$nlfs_exp" input > "$task_list"
task_kind=hybrid task_expect "nlfs reverse warm" 0 "$nlfs_pin" "$nlfs_hybrid" "PASS PASS" "cand cand"
task_expect "nlfs candidate failure isolated" 1 "$nlfs_pin" "${nlfs_invalid[0]}" "FAIL PASS" cand
task_expect "nlfs reference failure isolated" 2 "${nlfs_invalid[0]}" "$nlfs_pin" "ERROR PASS" "ref cand"
expect_accept "nlfs own failure reason" grep -Fq "cannot prepare MPI layout" "$task_jobs/$nlfs_exp/nlfs/mpi/$nlfs_pin/verdict"
