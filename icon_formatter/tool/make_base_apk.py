"""Builds the icon pack base APKs: the icon pack template compiled once with
empty drawable slots and placeholder res/xml files.

- assets/iconpack_base.apk: day slots only (slot_NNNN.png + calNN_D.png).
- assets/iconpack_base_night.apk (--night): the same plus night slots: the
  same slot_NNNN.png names in drawable-night-<density>, so aapt2 gives each
  slot a night configuration, filled with the dark-plate PNGs of the pack.
  Android picks them in night mode by itself. Calendar icons have no night
  slots (Android then uses the day ones).

On Android, N-Studio fills the slots with the pack's PNGs, writes
appfilter/drawable XML and mapping.json, re-signs the APK with apksig and
installs it through Shizuku (see android/.../DevicePack.kt).
Run on a PC with the Android SDK + JDK:  python tool/make_base_apk.py [--night]
"""
import base64
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

SLOTS = 2000
CAL_GROUPS = 12
DENSITIES = ('mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi')
PACK_ID = 'com.nstudio.pack.device'
PACK_NAME = 'N-Studio Pack'
# 1x1 transparent PNG
PNG = base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==')
PLACEHOLDER_XML = '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n</resources>\n'
# resource entry of a slot: res/drawable[-night]-<density>[-v<N>]/<name>.png
ENTRY_RE = re.compile(r'^res/drawable(-night)?-(mdpi|hdpi|xhdpi|xxhdpi|xxxhdpi)(?:-v\d+)?/([^/]+\.png)$')


def slot_names(count=SLOTS):
    # the night slots use the same names: one resource with a day and a night configuration
    return ['slot_%04d.png' % i for i in range(count)]


def cal_names():
    return ['cal%02d_%d.png' % (g, d) for g in range(CAL_GROUPS) for d in range(1, 32)]


def required_entries(night, night_count=SLOTS):
    """(night, density, name) of every resource entry the base must hold."""
    names = slot_names() + cal_names()
    out = [(False, q, n) for q in DENSITIES for n in names]
    if night:
        out += [(True, q, n) for q in DENSITIES for n in (slot_names(night_count) + cal_names())]
    return out


def parse_entry(zip_name):
    """(night, density, name) for a resource entry name, or None."""
    m = ENTRY_RE.match(zip_name)
    if not m:
        return None
    return (m.group(1) is not None, m.group(2), m.group(3))


def missing_entries(zip_names, night):
    have = {parse_entry(n) for n in zip_names} - {None}
    return [e for e in required_entries(night) if e not in have]


def build_template(template, proj, night):
    """Copies the template and writes the placeholder slots into the project."""
    shutil.copytree(template, proj, ignore=shutil.ignore_patterns('build', '.gradle', 'local.properties'))
    main = os.path.join(proj, 'app', 'src', 'main')
    xml = os.path.join(main, 'res', 'xml')
    os.makedirs(xml, exist_ok=True)
    os.makedirs(os.path.join(main, 'assets'), exist_ok=True)
    # one slot per icon in every launcher density (mdpi..xxxhdpi), the same names
    # in each folder: resources.arsc then holds 5 configs per slot and the phone
    # (DevicePack.kt) fills each config with the matching PNG. No nodpi slots.
    for q in DENSITIES:
        drw = os.path.join(main, 'res', 'drawable-' + q)
        os.makedirs(drw, exist_ok=True)
        for n in slot_names():
            _write(os.path.join(drw, n))
        # dynamic calendar icons: CAL_GROUPS apps x 31 days (calNN_1 .. calNN_31);
        # appfilter's <calendar prefix="calNN_"/> makes the launcher pick today's day
        for n in cal_names():
            _write(os.path.join(drw, n))
        if night:
            ndrw = os.path.join(main, 'res', 'drawable-night-' + q)
            os.makedirs(ndrw, exist_ok=True)
            for n in slot_names():
                _write(os.path.join(ndrw, n))
            for n in cal_names():
                _write(os.path.join(ndrw, n))
    for n in ('appfilter.xml', 'drawable.xml'):
        with open(os.path.join(xml, n), 'w', encoding='utf-8') as f:
            f.write(PLACEHOLDER_XML)
    with open(os.path.join(main, 'assets', 'mapping.json'), 'w') as f:
        f.write('[]')


def _write(path):
    with open(path, 'wb') as f:
        f.write(PNG)


def main(argv):
    night = '--night' in argv
    here = os.path.dirname(os.path.abspath(__file__))
    root = os.path.normpath(os.path.join(here, '..'))
    template = os.path.join(root, 'iconpack_template')
    dest = os.path.join(root, 'assets', 'iconpack_base_night.apk' if night else 'iconpack_base.apk')
    sdk = os.environ.get('ANDROID_HOME') or os.environ.get('ANDROID_SDK_ROOT') or r'D:\dev\android-sdk'
    work = tempfile.mkdtemp(prefix='ifbase_')
    proj = os.path.join(work, 'tpl')
    build_template(template, proj, night)
    with open(os.path.join(proj, 'local.properties'), 'w') as f:
        f.write('sdk.dir=%s\n' % sdk.replace('\\', '/'))
    # keep resource paths readable: the app finds slot files by name
    with open(os.path.join(proj, 'gradle.properties'), 'a') as f:
        f.write('\nandroid.enableResourceOptimizations=false\n')

    cmd = [os.path.join(proj, 'gradlew.bat' if os.name == 'nt' else 'gradlew'), 'assembleRelease', '--no-daemon', '-q',
           '-PpackId=' + PACK_ID, '-PpackName=' + PACK_NAME, '-PpackVersionCode=1', '-PpackVersionName=1.0']  # version patched on the phone (DevicePack.patchManifest)
    r = subprocess.run(cmd, cwd=proj, shell=(os.name == 'nt'))
    if r.returncode != 0:
        sys.exit('gradle failed')
    apk = os.path.join(proj, 'app', 'build', 'outputs', 'apk', 'release', 'app-release.apk')
    # DevicePack.kt fills every slot and calendar slot in every density: a missing
    # entry would leave a 1x1 placeholder on the phone, so refuse to publish the base
    missing = missing_entries(zipfile.ZipFile(apk).namelist(), night)
    if missing:
        sys.exit('base APK misses %d density entries, e.g. %s' % (len(missing), missing[:5]))
    shutil.copy(apk, dest)
    names = zipfile.ZipFile(dest).namelist()
    day = [n for n in names if parse_entry(n) and not parse_entry(n)[0] and parse_entry(n)[2].startswith('slot_')]
    night_count = len([n for n in names if parse_entry(n) and parse_entry(n)[0]])
    print(len(day) // len(DENSITIES), 'day slots x', len(DENSITIES), 'densities;', night_count, 'night entries;', dest, os.path.getsize(dest), 'bytes')
    shutil.rmtree(work, ignore_errors=True)


if __name__ == '__main__':
    main(sys.argv[1:])
