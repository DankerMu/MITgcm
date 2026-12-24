# shellcheck shell=bash disable=SC2154  # oracle-mpi.sh supplies the launcher and fixture
# A tiny distribution, installed by the real bootstrap with configure and make
# replaced at the package boundary. No external network or MPI installation.
export MPI_FIXTURE="$job_root"
cat > "$mpi_pkg/configure" <<'STUB'
#!/bin/sh
[ "$CC $FC" = "gcc gfortran" ] || exit 1
for arg in "$@"; do
  case "$arg" in
    --without-cray-xpmem) no_cray=yes ;;
    --without-xpmem) no_xpmem=yes ;;
  esac
done
[ "$no_cray" = yes ] && [ "$no_xpmem" = yes ] || exit 23
echo "${1#--prefix=}" > prefix
echo building >> "$(dirname "${1#--prefix=}")/builds"
[ ! -e reject ]
STUB
cat > "$mpi_pkg/mpi-fixture" <<'STUB'
#!/bin/sh
case "$1" in
  -j*) [ ! -e compile_error ] || exit 3; echo "$1" > jobs ;;
  install)
    [ ! -e install_error ] || exit 4
    root="${2#DESTDIR=}$(cat prefix)"
    mkdir -p "$root/bin" "$root/lib" "$root/include"
    cp mpirun jobs "$root/bin/"
    for name in mpicc mpif77 mpif90; do ln -s mpirun "$root/bin/$name"; done
    for name in include/mpi.h include/mpif.h lib/mpi.mod lib/libmpi.so lib/libmpi_mpifh.so; do
      echo fixture > "$root/$name"
    done
    [ ! -e missing ] || rm "$root/bin/mpif77" ;;
  *) exit 1 ;;
esac
STUB
cat > "$stub/mpi-curl" <<'STUB'
#!/bin/sh
echo fetch >> "$MPI_FIXTURE/fetches"
case "$*" in *https://download.open-mpi.org/release/open-mpi/v4.1/openmpi-4.1.0.tar.bz2*) ;; *) exit 1 ;; esac
if [ -n "${MPI_BAD_PAYLOAD:-}" ]; then echo damaged; else cat "$MPI_FIXTURE/source.tar.bz2"; fi
STUB
printf '#!/bin/sh\nexit 99\n' > "$job_tools/mpirun"
chmod +x "$mpi_pkg/configure" "$mpi_pkg/mpi-fixture" "$stub/mpi-curl" "$job_tools/mpirun"

mpi_tar="$job_root/source.tar.bz2"
mpi_pack() {
  COPYFILE_DISABLE=1 tar -cjf "$mpi_tar" -C "$job_root" openmpi || exit 1
  mpi_digest=$(shasum -a 256 "$mpi_tar" | cut -d ' ' -f1)
}
mpi_pack
