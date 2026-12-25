# shellcheck shell=bash disable=SC2154  # sourced by scripts/test-guardrails.sh
# A separate repository lets us compare commits with a dirty tree and index.
cp -R "$fx" "$tmp/sweep-list" && cd "$tmp/sweep-list" || exit 1
sweep_commit() {
  git add -f verification && git commit --quiet -m "test(oracle): $1" || exit 1
}

# Fail the listing even if a remote call was attempted and its status ignored.
mkdir "$tmp/list-tools" || exit 1
for sweep_tool in ssh sbatch; do
  printf '#!/bin/sh\ntouch "%s/contacted"\nexit 33\n' "$tmp" > "$tmp/list-tools/$sweep_tool"
  chmod +x "$tmp/list-tools/$sweep_tool" || exit 1
done
sweep_list() {
  PATH="$tmp/list-tools:$PATH" make -s sweep-list "$@" > "$tmp/listed"
  local status=$?
  if [ -f "$tmp/contacted" ]; then echo "unexpected cluster access" >&2; return 1; fi
  if [ -f escaped ]; then echo "REV executed as a command" >&2; return 1; fi
  if [ "$status" -ne 0 ] && [ -s "$tmp/listed" ]; then echo "partial listing" >&2; return 1; fi
  return "$status"
}

# Match the complete listing. A substring check would miss extra rows.
sweep_output() {
  local want=$1
  shift
  sweep_list "$@" && diff -u - "$tmp/listed" <<< "$want"
}

sweep_error() {
  expect_exact "sweep: $1" 2 "$2" sweep_list "${@:3}"
}

sweep_error "empty scope" "sweep: no experiments in scope"
touch sweep-list || exit 1
mkdir -p verification/exp1/input && touch verification/exp1/input/data || exit 1
sweep_commit "first forward experiment"
sweep_first=$(git rev-parse HEAD)
sweep_one="sweep: candidate=$sweep_first experiments=1 cases=1 single=1 mpi=0 mth=0 coupled=0
exp1	input	single"
expect_accept "sweep: new forward experiment" sweep_output "$sweep_one"
rm sweep-list || exit 1

# The decoys include nested names, alternate builds, adjoints and non-trees.
for sweep_dir in exp1/{code_min,code_alt,input_min,input_ad,input_tap,input_oad,input_{ad,tap,oad}.alt} \
  exp1/{input.A/resources,input.z+1} plain/{code,code_alt,input,input.alt} nocode/{code_alt,code_min,input} \
  noinput/{code,input.alt} nested/sub/{code,input} blobs/input links/{code,input} \
  cpl_aim+ocn/{code,input,input_other,input.decoy,code_cpl,code_ocn,code_atm,input_{cpl,ocn,atm}{,.icedyn}}; do
  mkdir -p "verification/$sweep_dir" && touch "verification/$sweep_dir/data" || exit 1
done
touch verification/exp1/{code/SIZE.h_mpi,input/eedata.mth,input.z+1/eedata.mth} \
  verification/plain/{input.alt/eedata.mth,code/SIZE.h_mpi.extra,code_alt/SIZE.h_mpi} verification/blobs/code || exit 1
chmod +x verification/exp1/input.z+1/eedata.mth || exit 1
ln -s ../exp1/input verification/noinput/input || exit 1
ln -s ../exp1/code verification/nocode/code || exit 1
ln -s input verification/links/input.link || exit 1
ln -s data verification/links/code/SIZE.h_mpi || exit 1
mkdir verification/links/input/eedata.mth && touch verification/links/input/eedata.mth/data || exit 1
sweep_commit "multiple modes and input sets"
sweep_head=$(git rev-parse HEAD)
sweep_all="sweep: candidate=$sweep_head experiments=4 cases=13 single=6 mpi=3 mth=2 coupled=2
cpl_aim+ocn	input	coupled
cpl_aim+ocn	icedyn	coupled
exp1	input	single
exp1	A	single
exp1	z+1	single
exp1	input	mpi
exp1	A	mpi
exp1	z+1	mpi
exp1	input	mth
exp1	z+1	mth
links	input	single
plain	input	single
plain	alt	single"
expect_accept "sweep: exact cases and mode counts" sweep_output "$sweep_all"
expect_accept "sweep: explicit historical revision" sweep_output "$sweep_one" REV="$sweep_first"
git tag -a -m "historical candidate" sweep-first "$sweep_first" || exit 1
expect_accept "sweep: tag resolves to the commit" sweep_output "$sweep_one" REV=sweep-first
git replace "$sweep_first" "$sweep_head" || exit 1
expect_accept "sweep: local replacement refs cannot change a commit" sweep_output "$sweep_one" REV="$sweep_first"
git replace -d "$sweep_first" > /dev/null || exit 1
git rm -q verification/exp1/code/SIZE.h_mpi || exit 1
touch verification/plain/input/eedata.mth
expect_accept "sweep: index and working tree have no effect" sweep_output "$sweep_all"
git restore --staged --worktree verification && rm verification/plain/input/eedata.mth || exit 1

for sweep_rev in missing 'HEAD^{tree}' HEAD:Makefile --help "\$(shell touch escaped)" "\$(touch escaped)"; do
  sweep_error "invalid revision $sweep_rev" "sweep: REV does not name a commit" REV="$sweep_rev"
done

for sweep_bad in 'bad name' $'bad\nname' '网格'; do
  mkdir -p "verification/$sweep_bad"/{code,input} && touch "verification/$sweep_bad"/{code,input}/data || exit 1
  sweep_commit "unsafe experiment"
  sweep_error "unsafe experiment" "sweep: invalid case name"
  git checkout --quiet "$sweep_head" || exit 1
done
for sweep_bad in '' . .. 'broken name' input; do
  sweep_bad_dir="verification/plain/input.$sweep_bad"
  mkdir "$sweep_bad_dir" && touch "$sweep_bad_dir/data" || exit 1
  sweep_commit "invalid alternate"
  sweep_message="invalid case name"
  if [ "$sweep_bad" = input ]; then sweep_message="conflicts with the main input"; fi
  sweep_error "invalid alternate $sweep_bad" "$sweep_message"
  git checkout --quiet "$sweep_head" || exit 1
done
for sweep_part in cpl ocn atm; do
  for sweep_suffix in '' .icedyn; do
    git rm -qr "verification/cpl_aim+ocn/input_$sweep_part$sweep_suffix" || exit 1
    sweep_commit "missing coupled input"
    sweep_error "missing $sweep_part$sweep_suffix" "sweep: cpl_aim+ocn"
    git checkout --quiet "$sweep_head" || exit 1
  done
done

# Simulate failure or truncation after Git has already emitted valid records.
cat > "$tmp/list-tools/git" <<'STUB'
#!/bin/sh
"$SWEEP_GIT" "$@" || exit 1
case " $* " in
  *" ls-tree "*)
    if [ "$SWEEP_CUT" = yes ]; then printf partial; else exit 9; fi ;;
esac
STUB
chmod +x "$tmp/list-tools/git" || exit 1
SWEEP_GIT=$(command -v git) sweep_error "failed tree read" "cannot read candidate tree"
SWEEP_GIT=$(command -v git) SWEEP_CUT=yes sweep_error "truncated listing" "incomplete verification tree"
cd "$fx" || exit 1
