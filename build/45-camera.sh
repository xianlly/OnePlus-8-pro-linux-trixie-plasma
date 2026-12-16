#!/bin/sh
# Stage 45: camera — patched libcamera 0.8.0 + plasma-camera.
#
# The kernel already ships the OnePlus camera drivers (imx689 / imx586 / s5k3m5 /
# imx471 + the VCMs, qcom_camss). The user space comes from the Nura port:
# libcamera 0.8.0 + its 17 libcamera patches (sensor properties, contrast
# autofocus, phase-detection AF, nearly-grey AWB) + the 16 softisp tuning YAMLs,
# plus the Plasma Camera app.
#
# Verified on the device 2026-12-16: `cam -l` lists the 5 cameras and
# plasma-camera streams the main imx689 at 4000x3000 with autofocus running.
set -eu
. "$(dirname "$0")/lib.sh"

need_root

say "camera: build dependencies"
chroot_run "$ROOT" apt-get install -y \
    build-essential meson ninja-build pkg-config \
    libglib2.0-dev libdrm-dev libgnutls28-dev libyaml-dev libjpeg-dev libtiff-dev \
    libpng-dev libevent-dev libudev-dev libdw-dev libgudev-1.0-dev \
    libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev \
    python3-jinja2 python3-yaml python3-ply libssl-dev libyuv-dev \
    cmake extra-cmake-modules qt6-base-dev qt6-declarative-dev qt6-multimedia-dev \
    qt6-svg-dev qt6-sensors-dev libkf6config-dev libkf6coreaddons-dev libkf6i18n-dev \
    libkirigami-dev libexiv2-dev gettext \
    qml6-module-qtmultimedia qml6-module-qtquick-controls qml6-module-qtquick-layouts \
    qml6-module-qtquick-dialogs 2>&1 | tail -3

say "camera: Nura patches + softisp tuning into the chroot"
rm -rf "$ROOT/tmp/camera"
mkdir -p "$ROOT/tmp/camera/patches" "$ROOT/tmp/camera/tuning"
cp -a "$REPO/patches/libcamera/." "$ROOT/tmp/camera/patches/"
cp -a "$REPO/patches/libcamera-tuning/." "$ROOT/tmp/camera/tuning/"

cat > "$ROOT/tmp/camera/build.sh" <<'EOF'
#!/bin/sh
set -eu
export LC_ALL=C DEBIAN_FRONTEND=noninteractive
cd /tmp/camera

# ---------------------------------------------------------------- libcamera --
if [ ! -f libcamera-0.8.0.tar.gz ]; then
    python3 - <<'PY'
import urllib.request
urllib.request.urlretrieve(
    'https://deb.debian.org/debian/pool/main/libc/libcamera/libcamera_0.8.0.orig.tar.gz',
    '/tmp/camera/libcamera-0.8.0.tar.gz')
PY
fi
rm -rf src-libcamera && mkdir src-libcamera
tar -xf libcamera-0.8.0.tar.gz -C src-libcamera
S=$(ls -d src-libcamera/libcamera-v0.8.0-* | head -1)
cd "$S"

# The 17 Nura patches. Two hunks expect the quad-bayer baseline that Debian's
# 0.8.0 tarball does not have; they are adapted by hand below.
for p in /tmp/camera/patches/*.patch; do
    patch -p1 --batch --forward --silent < "$p" >/dev/null 2>&1 || true
done

python3 - <<'PY'
# 0008 (debayer_egl): statistics over the whole input frame; no quadBayer_ in 0.8.0
p = 'src/libcamera/software_isp/debayer_egl.cpp'
s = open(p).read()
old = ("\t/*\n\t * Don't pass x,y from window_ since process() already adjusts for it.\n"
       "\t * But crop the window to 2/3 of its width and height for speedup.\n"
       "\t */\n\tstats_->setWindow(Rectangle(window_.size()));\n")
new = ("\t/*\n\t * The GPU scales the whole input frame to the output size, so the\n"
       "\t * statistics have to cover the whole input frame too. The statistics\n"
       "\t * get the unadjusted input buffer: using the output size here would\n"
       "\t * measure only the top left corner of the image.\n"
       "\t */\n\tstats_->setWindow(Rectangle(inputCfg.size));\n")
assert old in s, 'debayer_egl.cpp: hunk not found'
open(p, 'w').write(s.replace(old, new, 1))

# 0011 (swstats_cpu.h): the nearly-grey white balance needs the grey accumulators
p = 'include/libcamera/internal/software_isp/swstats_cpu.h'
s = open(p).read()
old = "\tunsigned int sumShift_;\n\n\tstd::vector<SwIspStats> stats_;"
new = ("\tunsigned int sumShift_;\n\n"
       "\t/* White balance gains (1.0 = 256) and black level for the grey test */\n"
       "\tunsigned int greyGainR_ = 256;\n"
       "\tunsigned int greyGainB_ = 256;\n"
       "\tunsigned int greyBlack_ = 0;\n\n"
       "\tstd::vector<SwIspStats> stats_;")
assert old in s, 'swstats_cpu.h: hunk not found'
open(p, 'w').write(s.replace(old, new, 1))
print('  patched the two quad-bayer hunks for 0.8.0')
PY

# softisp tuning YAMLs (the source only ships uncalibrated.yaml)
cp /tmp/camera/tuning/*.yaml src/ipa/softisp/data/
python3 - <<'PY'
import glob, os, re
names = sorted(os.path.basename(x) for x in glob.glob('src/ipa/softisp/data/*.yaml'))
p = 'src/ipa/softisp/data/meson.build'
s = open(p).read()
new = "conf_files = files([\n" + "".join("    '%s',\n" % n for n in names) + "])\n"
s = re.sub(r"conf_files = files\(\[.*?\]\)\n", new, s, flags=re.S)
open(p, 'w').write(s)
print('  tuning files:', len(names))
PY

meson setup build -Dbuildtype=release -Dpipelines=simple,virtual -Dipas=softisp \
    -Dcam=enabled -Dqcam=disabled -Ddocumentation=disabled -Dgstreamer=disabled \
    -Dpycamera=disabled -Dlc-compliance=disabled -Dtest=false -Dv4l2=enabled \
    2>&1 | tail -3
ninja -C build -j"$(nproc)" 2>&1 | tail -3
ninja -C build install 2>&1 | tail -2
ldconfig

# ------------------------------------------------------------ plasma-camera --
cd /tmp/camera
if [ ! -f plasma-camera-26.08.2.orig.tar.xz ]; then
    python3 - <<'PY'
import urllib.request
urllib.request.urlretrieve(
    'https://deb.debian.org/debian/pool/main/p/plasma-camera/plasma-camera_26.08.2.orig.tar.xz',
    '/tmp/camera/plasma-camera-26.08.2.orig.tar.xz')
PY
fi
rm -rf pc-src && mkdir pc-src
tar -xf plasma-camera-26.08.2.orig.tar.xz -C pc-src
P=$(ls -d pc-src/plasma-camera-* | head -1)
# 26.08.2 expects the libcamera 0.9 property names; 0.8.0 uses Location*
sed -i 's/libcamera::properties::CameraLocationExternal/libcamera::properties::LocationExternal/g;
        s/libcamera::properties::CameraLocationFront/libcamera::properties::LocationFront/g' \
    "$P/src/plasmacamera.cpp"
cmake -S "$P" -B "$P/build" -DCMAKE_BUILD_TYPE=Release 2>&1 | tail -3
cmake --build "$P/build" -j"$(nproc)" 2>&1 | tail -3
cmake --install "$P/build" 2>&1 | tail -2
ldconfig

echo "  libcamera: $(ldconfig -p | grep -c 'libcamera.so.0.8')"
echo "  tuning:    $(ls /usr/local/share/libcamera/ipa/softisp/*.yaml | wc -l) yaml"
echo "  app:       $(ls -l /usr/bin/plasma-camera | awk '{print $5}') bytes"
EOF

chroot_run "$ROOT" sh /tmp/camera/build.sh
rm -rf "$ROOT/tmp/camera"

say "camera: summary"
echo "  libcamera: $(ls "$ROOT"/usr/local/lib/aarch64-linux-gnu/libcamera.so.0.8.0 2>/dev/null | wc -l) library"
echo "  tuning:    $(ls "$ROOT"/usr/local/share/libcamera/ipa/softisp/*.yaml 2>/dev/null | wc -l) yaml"
echo "  app:       $(ls -l "$ROOT/usr/bin/plasma-camera" 2>/dev/null | awk '{print $5}') bytes"
[ -x "$ROOT/usr/bin/plasma-camera" ] || die "plasma-camera not installed"

say "done"
