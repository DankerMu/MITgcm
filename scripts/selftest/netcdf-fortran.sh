# shellcheck shell=bash disable=SC2154  # section 16 supplies the stub login node
# Two local payloads. The release version varies independently of their bytes.
netcdf_pins() {
  nc_dev=$(printf dev | shasum -a 256 | cut -d ' ' -f1)
  nc_lib=$(printf '%s' "${NC_RUNTIME:-runtime}" | shasum -a 256 | cut -d ' ' -f1)
  rewrite_constraint '^      version: .*$' "      version: \"$1\""
  rewrite_constraint '^      libnetcdff_dev_sha256: .*$' "      libnetcdff_dev_sha256: \"$nc_dev\""
  rewrite_constraint '^      libnetcdff7_sha256: .*$' "      libnetcdff7_sha256: \"$nc_lib\""
}
cp constraints.yaml "$tmp/constraints"
netcdf_pins 4.6+fixture
cat > "$stub/curl" <<'STUB'
#!/bin/sh
case "$4" in https://download.open-mpi.org/*) exec "$(dirname "$0")/mpi-curl" "$@" ;; esac
[ "$USER" = zoltan ] && [ "$1 $2 $3 $4" = "-qfsSL --proto =https -o" ] || exit 1
name=${5##*/}
[ "$6" = "https://archive.ubuntu.com/ubuntu/pool/universe/n/netcdf-fortran/$name" ] || exit 1
echo "$name" >> fetches
if [ "$NC_FAIL" = download ]; then echo "login7 quartz $PWD"; exit 9; fi
case "$name" in
  libnetcdff-dev_*_amd64.deb) printf dev > "$5" ;;
  libnetcdff7_*_amd64.deb) printf '%s' "${NC_RUNTIME:-runtime}" > "$5" ;;
  *) exit 1 ;;
esac
if [ "$NC_FAIL" = "${name%%_*}" ]; then echo corrupt > "$5"; fi
STUB
cat > "$stub/dpkg-deb" <<'STUB'
#!/bin/sh
echo unpack >> extractions
[ "$USER" = zoltan ] && [ "$1" = -x ] && [ "$NC_FAIL" != extraction ] || exit 1
lib="$3/usr/lib/x86_64-linux-gnu" inc="$3/usr/include"
mkdir -p "$lib" "$inc"
case "$(cat "$2")" in
  dev)
    echo include > "$inc/netcdf.inc"
    echo module > "$inc/netcdf.mod"
    echo static > "$lib/libnetcdff.a"
    ln -s libnetcdff.so.7 "$lib/libnetcdff.so" ;;
  runtime*) echo shared > "$lib/libnetcdff.so.7" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$stub/curl" "$stub/dpkg-deb"
