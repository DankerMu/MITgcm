# shellcheck shell=bash disable=SC2154  # sourced by job.sh in a single comparison
# Select from the commit, not the export: export-ignore may hide a source.
# With a checkout argument also require every selected file to be present.
candidate_kind() (
  set -o pipefail
  shopt -s nocasematch
  local path kind=pure pattern="\.($extensions)$"
  git --git-dir="$DIR/repo.git" ls-tree -rz --name-only "$CAND" -- "$source_dir/" "$glue_dir/" | {
    while IFS= read -r -d '' path; do
      [[ $path =~ $pattern ]] || continue
      kind=hybrid
      if [ "$#" -gt 0 ]; then
        [ -f "$1/$path" ] && [ ! -L "$1/$path" ] || exit 1
      fi
    done
    echo "$kind"
  }
)

hybrid_settings() {
  read -r recipe entry_symbol source_dir glue_dir extensions &&
    [[ $recipe =~ ^[[:alnum:]_-]+/[[:alnum:]_.-]+\.sh$ && $entry_symbol =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ &&
       $extensions =~ ^[a-zA-Z0-9]+([|][a-zA-Z0-9]+)*$ &&
       $source_dir = "${recipe%/*}/"* && $glue_dir = "${recipe%/*}/"* ]]
}

select_build() {
  if [ "$MODE" = compare ]; then
    hybrid_settings < "$harness/hybrid.pin" || give_up "invalid hybrid settings"
    build_kind=$(candidate_kind) || give_up "could not check out the candidate $CAND"
  fi
}

select_driver() {
  if [ "$build_kind" != hybrid ] || [ "$1" != "$work/cand" ] || [ "${2##*/}" = build_cpl ]; then return 0; fi
  if [ ! -f "$1/$recipe" ] || [ ! -x "$1/$recipe" ] || [ -L "$1/$recipe" ]; then
    build_problem="missing hybrid recipe $recipe"
  elif ! candidate_kind "$1" >/dev/null; then
    build_problem="missing hybrid source"
  elif [ -L "$2" ] || ! rm -f "$2/genmake.out" "$2/mitgcmuv"; then
    build_problem="cannot clear hybrid build products"
  else
    # shellcheck disable=SC2034  # build_component uses both outputs in job.sh.
    driver="$1/$recipe" units="$2.hybrid"
    return 0
  fi
  return 1
}

check_hybrid() {
  local exe="$1/mitgcmuv" log="$1/genmake.out" packages=0
  build_problem=$(check_packages "$log") || packages=$?
  if [ "$packages" -ne 1 ] && [ "$2" -ne 0 ]; then
    build_problem="hybrid recipe failed (exit $2)"
  elif [ "$packages" -eq 0 ]; then
    if [ -f "$exe" ] && [ ! -L "$exe" ] && [ -x "$exe" ] && (
      set -o pipefail
      nm --defined-only "$exe" | awk -v entry="$entry_symbol" '
        NF == 3 && $1 ~ /^[a-fA-F0-9]+$/ && $2 ~ /^[TW]$/ && $3 == entry { found=1 }
        END { exit !found }'
    ); then return 0; fi
    # shellcheck disable=SC2034  # build_once records this reason for every input.
    build_problem="missing entry symbol $entry_symbol"
  fi
  if [ "$packages" -ne 2 ]; then tail -n 15 "$log" 2>/dev/null | sed 's/^/  /' >&2; fi
  return 1
}

# Keep the MPI overlay private to this build. The ocean's 4 x 11 tiles
# plus four blank tiles cover the cube. nlfs needs 4 x 12 active tiles.
mpi_mods() (
  local dir="$1/verification/$EXP" file name
  if [ -n "$mpi_nsx" ]; then
    for file in "$1/verification" "$dir" "$dir/code" "$dir/build"; do
      [ ! -L "$file" ] || exit 1
    done
  fi
  cd "$dir" && mkdir mpi-mods || exit 1
  if [ -n "$mpi_nsx" ]; then
    python3 - "$mpi_nsx" <<'PY' || exit 1
from pathlib import Path
import re, stat, sys

src = Path("code/SIZE.h_mpi")
if not stat.S_ISREG(src.lstat().st_mode):
    sys.exit("not a regular MPI size header")
# Refuse unfamiliar or ambiguous geometry. Change only the nSx token,
# preserving every other byte, including fixed-form spacing and comments.
expected = {b"snx": 16, b"sny": 8, b"nsx": 11, b"nsy": 1, b"npx": 4, b"npy": 1}
field = re.compile(rb"\b(?:" + b"|".join(expected) + rb")\s*=", re.I)
lines = src.read_bytes().splitlines(keepends=True)
for i, line in enumerate(lines):
    code = line.split(b"!", 1)[0].rstrip()
    if line[:1] in b"Cc*" or not field.search(code):
        continue
    m = re.fullmatch(rb"     &[ \t]*([a-zA-Z]+)[ \t]*=[ \t]*([0-9]+)[ \t]*,", code)
    if not m or expected.pop(m[1].lower(), None) != int(m[2]):
        sys.exit("unexpected nlfs MPI geometry")
    if m[1].lower() == b"nsx":
        lines[i] = line[:m.start(2)] + sys.argv[1].encode("ascii") + line[m.end(2):]
if expected:
    sys.exit("incomplete nlfs MPI geometry")
with open("mpi-mods/SIZE.h", "xb") as out:
    out.writelines(lines)
PY
  fi
  for file in code/*_mpi; do
    name=${file##*/}
    if [ -n "$mpi_nsx" ] && [ "$name" = SIZE.h_mpi ]; then continue; fi
    [ -f "$file" ] && ln -s "../$file" "mpi-mods/${name%_mpi}" || exit 1
  done
)

# MNC's first-free mkdir must run in rank order. Every rank enters
# MNC_READPARMS, including ranks which do not request a directory.
# SINGLE_DISK_IO would put a second collective in OPEN_COPY_DATA_FILE.
mnc_rules() {
  cat > "$1.mk" <<'MAKE' || return 1
# The optfile replaces INCLUDES. The external .inc needs the build directory
# to find the experiment headers even when cpp reads the source from stdin.
mnc_readparms.f mnc_readparms.for: DEFINES += -I. -include '$(basename $(MAKEFILES)).inc'
MAKE
  cat > "$1.inc" <<'FORTRAN'
#include "MNC_OPTIONS.h"
#if defined(SINGLE_DISK_IO) || !defined(ALLOW_USE_MPI)
#error Ordered MNC requires MPI with independent parameter reads
#else
      SUBROUTINE MNC_READPARMS(myThid)
      IMPLICIT NONE
#include "SIZE.h"
#include "EEPARAMS.h"
#include "EESUPPORT.h"
#include "MNC_COMMON.h"
#include "PARAMS.h"
#include "MNC_PARAMS.h"
      INTEGER myThid, turn, mpiRC
      LOGICAL created
      DO turn = 0, numberOfProcs-1
       IF (myProcId.EQ.turn) THEN
        CALL MNC_LOCAL_READPARMS(myThid)
        IF (useMNC) THEN
         IF (mnc_use_outdir.AND.
     &       (mnc_outdir_num.OR.mnc_outdir_date)) THEN
C         mnccdir returns a name even when mkdir failed.
          INQUIRE(FILE=mnc_out_path,EXIST=created)
          IF (.NOT.created) GOTO 900
         ENDIF
        ENDIF
       ENDIF
       CALL MPI_BARRIER(MPI_COMM_MODEL,mpiRC)
       IF (mpiRC.NE.MPI_SUCCESS) GOTO 900
      ENDDO
      RETURN
  900 CALL MPI_ABORT(MPI_COMM_MODEL,1,mpiRC)
      STOP 1
      END
#define MNC_READPARMS MNC_LOCAL_READPARMS
#endif
FORTRAN
}

check_mnc() {
  local src="$1/mnc_readparms" config="$1/PACKAGES_CONFIG.h"
  [ -f "$config" ] && [ ! -L "$config" ] && [ -s "$config" ] || return 1
  if [ ! -f "$src.F" ]; then
    awk '$1=="#define" && $2=="ALLOW_MNC" { exit 1 }' "$config"
    return
  fi
  if [ -f "$src.for" ]; then src="$src.for"; else src="$src.f"; fi
  [ -f "$src" ] && [ ! -L "$src" ] && awk '
    { gsub(/[[:space:]]/, ""); $0=tolower($0) }
    /^subroutinemnc_readparms\(/ { entry++ }
    /^subroutinemnc_local_readparms\(/ { body++ }
    /^callmnc_local_readparms\(/ { call++ }
    /^callmpi_barrier\(mpi_comm_model,/ { barrier++ }
    END { exit !(entry==1 && body==1 && call==1 && barrier==1) }
  ' "$src"
}

check_output_rules() {
  local check label
  case "$RUNMODE" in
    mpi) check=check_mnc label="MNC directory order" ;;
    mth) check=check_lsr label="collective LSR messages" ;;
    *) return 0 ;;
  esac
  [ -d "$1" ] && [ ! -L "$1" ] && "$check" "$1" && return 0
  # shellcheck disable=SC2034  # build_once publishes this failure for the entire group.
  build_problem="cannot verify $label"
  return 1
}
