#!/usr/bin/env python3
"""Build and verify DayVDO with the active Xcode SDK.

Defaults to an isolated app bundle. Requires Xcode 27 or later.
"""
import argparse
import base64
import binascii
import datetime
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile
from urllib.parse import urlparse

ROOT = Path(__file__).resolve().parents[1]
APP_ICON = ROOT / 'Design' / 'AppIcon' / 'DayVDO.icon'
LANGUAGES = ('zh-Hans', 'zh-Hant', 'en', 'ja', 'ko', 'es', 'fr', 'de')
VERSION = '1.0.0'
DISTRIBUTION_ID = 'com.wuyuchen.DayVDO'
UPDATE_FEED = 'https://github.com/AlIenwww/DayVDO/releases/latest/download/appcast.xml'


def run(*args, capture=False):
    return subprocess.run([str(a) for a in args], cwd=ROOT, check=True,
                          text=True, stdout=subprocess.PIPE if capture else None).stdout


def verify_binary(binary, sdk, minimum):
    report = run('xcrun', 'vtool', '-show-build', binary, capture=True)
    for key, expected in [('sdk', sdk), ('minos', minimum)]:
        values = re.findall(r'^\s*' + key + r'\s+(\S+)', report, re.MULTILINE)
        if not values or any(tuple(map(int, v.split('.'))) != tuple(map(int, expected.split('.'))) for v in values):
            raise RuntimeError(f'{binary}: expected {key} {expected}, got {values}')
    return report


def sign_app(stage, framework, identity):
    if identity is None:
        run('codesign', '--force', '--deep', '--sign', '-', stage)
    else:
        inner = framework / 'Versions' / 'Current'
        for component in [inner / 'Autoupdate', inner / 'Updater.app', framework, stage]:
            run('codesign', '--force', '--options', 'runtime', '--timestamp', '--sign', identity, component)
    run('codesign', '--verify', '--deep', '--strict', stage)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--configuration', choices=('debug', 'release'), default='debug')
    parser.add_argument('--test', action='store_true', help='Run the complete Swift test suite before packaging')
    parser.add_argument('--test-data', type=Path, help='Debug only: explicit isolated UI fixture file')
    parser.add_argument('--output-dir', type=Path, default=ROOT / 'dist' / 'macOS27')
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--distribution', action='store_true', help='Build the Developer ID signed DayVDO app')
    mode.add_argument('--ad-hoc-distribution', action='store_true',
                      help='Build the ad-hoc signed DayVDO app with GitHub updates')
    mode.add_argument('--local-app', action='store_true', help='Build a local DayVDO.app that uses the normal data folder')
    parser.add_argument('--signing-identity', help='Developer ID Application identity for distribution')
    parser.add_argument('--version', default=VERSION)
    parser.add_argument('--build-number', help='Increasing CFBundleVersion for Sparkle')
    parser.add_argument('--update-public-key', help='Sparkle Ed25519 public key, in base64')
    parser.add_argument('--update-feed-url', help='Override the update feed for an isolated test build')
    args = parser.parse_args()
    if args.test_data and args.configuration != 'debug':
        parser.error('--test-data requires a Debug build')
    if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', args.version):
        parser.error('--version must use major.minor.patch')
    if args.build_number is not None and not re.fullmatch(r'[1-9][0-9]*(\.[0-9]+){0,2}', args.build_number):
        parser.error('--build-number must be a positive version of up to three numeric components')
    distribution = args.distribution or args.ad_hoc_distribution
    if distribution and (args.configuration != 'release' or args.update_feed_url or not args.update_public_key):
        parser.error('Distribution requires a Release build, the GitHub update feed and a Sparkle public key')
    if args.distribution:
        if not args.signing_identity:
            parser.error('--distribution requires a Developer ID signing identity')
    elif args.signing_identity:
        parser.error('--signing-identity is only used with --distribution')
    if args.local_app and (args.configuration != 'release' or args.update_feed_url or args.update_public_key):
        parser.error('--local-app requires a Release build; update feeds are configured separately')

    feed_url = UPDATE_FEED if distribution else args.update_feed_url
    if feed_url or args.update_public_key:
        if not (feed_url and args.update_public_key and args.build_number):
            parser.error('An update-enabled build requires a feed URL, public key, and build number')
        try:
            key = base64.b64decode(args.update_public_key, validate=True)
        except binascii.Error:
            key = b''
        if len(key) != 32:
            parser.error('The Sparkle public key must contain 32 base64-encoded bytes')
        feed = urlparse(feed_url)
        if not feed.hostname or not (feed.scheme == 'https'
                or feed.scheme == 'http' and feed.hostname in ('localhost', '127.0.0.1', '::1') and not distribution):
            parser.error('The update feed must use HTTPS, or loopback HTTP for an isolated test')
    sdk_path = run('xcrun', '--sdk', 'macosx', '--show-sdk-path', capture=True).strip()
    sdk = run('xcrun', '--sdk', 'macosx', '--show-sdk-version', capture=True).strip()
    if int(sdk.split('.')[0]) < 27:
        raise RuntimeError('Select Xcode 27 or later with xcode-select before building.')
    package = json.loads(run('xcrun', 'swift', 'package', 'dump-package', capture=True))
    minimum = next(p['version'] for p in package['platforms'] if p['platformName'] == 'macos')
    # Swift Build in Xcode 27 can record the deployment target as the SDK version.
    # Pass the *actual* SDK and deployment target to the linker, then verify Mach-O.
    common = ['--sdk', sdk_path, '-c', args.configuration,
              '-Xlinker', '-platform_version', '-Xlinker', 'macos',
              '-Xlinker', minimum, '-Xlinker', sdk]
    run('xcrun', 'swift', 'build', *common)
    if args.test:
        run('xcrun', 'swift', 'test', *common)
    products = Path(run('xcrun', 'swift', 'build', *common, '--show-bin-path', capture=True).strip())
    executable = products / 'DayVDO'
    build_report = verify_binary(executable, sdk, minimum)
    sparkle = products / 'Sparkle.framework'
    if not sparkle.is_dir():
        raise RuntimeError(f'SwiftPM did not produce the Sparkle framework at {sparkle}.')
    resource_bundle = products / 'DayVDO_DayVDO.bundle'
    resource_root = resource_bundle / 'Contents' / 'Resources'
    if not resource_root.is_dir():
        resource_root = resource_bundle
    for language in LANGUAGES:
        run('plutil', '-lint', resource_root / f'{language}.lproj' / 'Localizable.strings')

    output = args.output_dir.resolve()
    output.mkdir(parents=True, exist_ok=True)
    isolated = not (distribution or args.local_app)
    app_name = f'DayVDO macOS27 {args.configuration.title()}' if isolated else 'DayVDO'
    bundle_id = f'{DISTRIBUTION_ID}.CompatibilityTest.{args.configuration}' if isolated else DISTRIBUTION_ID
    app = output / f'{app_name}.app'
    # Never overwrite an arbitrary existing application or silently replace a running one.
    if app.exists():
        raise RuntimeError(f'Output exists: {app}. Choose a new --output-dir.')
    with tempfile.TemporaryDirectory(prefix='dayvdo-package-', dir=output) as temporary:
        stage = Path(temporary) / app.name
        contents = stage / 'Contents'
        resources = contents / 'Resources'
        (contents / 'MacOS').mkdir(parents=True)
        resources.mkdir()
        shutil.copy2(executable, contents / 'MacOS' / 'DayVDO')
        shutil.copytree(resource_bundle, resources / resource_bundle.name)
        framework = contents / 'Frameworks' / sparkle.name
        shutil.copytree(sparkle, framework, symlinks=True)
        if not (framework / 'Sparkle').is_file():
            raise RuntimeError(f'Missing the embedded Sparkle executable in {framework}.')
        # DayVDO is unsandboxed and does not enable Sparkle's XPC services.
        services = framework / 'Versions' / 'Current' / 'XPCServices'
        if services.is_dir():
            shutil.rmtree(services)
        services_link = framework / 'XPCServices'
        if services_link.is_symlink():
            services_link.unlink()
        icon_info = Path(temporary) / 'AppIconInfo.plist'
        run('xcrun', 'actool', APP_ICON, '--compile', resources, '--platform', 'macosx',
            '--minimum-deployment-target', minimum, '--app-icon', APP_ICON.stem,
            '--output-partial-info-plist', icon_info, '--output-format', 'human-readable-text')
        with icon_info.open('rb') as f:
            icon_metadata = plistlib.load(f)
        if (icon_metadata.get('CFBundleIconName') != APP_ICON.stem
                or icon_metadata.get('CFBundleIconFile') != APP_ICON.stem
                or not (resources / 'Assets.car').is_file()
                or not (resources / f'{APP_ICON.stem}.icns').is_file()):
            raise RuntimeError(f'Xcode did not produce the expected app icon from {APP_ICON}.')
        info = {
            **icon_metadata,
            'CFBundleIdentifier': bundle_id, 'CFBundleName': app_name,
            'CFBundleDisplayName': app_name, 'CFBundleExecutable': 'DayVDO',
            'CFBundlePackageType': 'APPL', 'CFBundleInfoDictionaryVersion': '6.0',
            'CFBundleShortVersionString': args.version,
            'CFBundleVersion': args.build_number or datetime.datetime.now().strftime('%Y%m%d%H%M%S'),
            'CFBundleDevelopmentRegion': 'zh-Hans', 'CFBundleLocalizations': list(LANGUAGES),
            'NSPrincipalClass': 'NSApplication',
            'NSHighResolutionCapable': True, 'LSMinimumSystemVersion': minimum,
            'DTSDKName': f'macosx{sdk}', 'DayVDOIsolatedTesting': isolated,
        }
        if feed_url:
            info.update({
                'SUFeedURL': feed_url, 'SUPublicEDKey': args.update_public_key,
                'SUEnableAutomaticChecks': True, 'SUAutomaticallyUpdate': False,
                'SUVerifyUpdateBeforeExtraction': True, 'SURequireSignedFeed': True,
            })
            if feed.scheme == 'http':
                info['NSAppTransportSecurity'] = {'NSAllowsLocalNetworking': True}
        if args.test_data:
            info['DayVDOIsolatedTesting'] = False
            info['DayVDOTestingDataPath'] = str(args.test_data.resolve())
        with (contents / 'Info.plist').open('wb') as f:
            plistlib.dump(info, f)
        run('plutil', '-lint', contents / 'Info.plist')
        verify_binary(contents / 'MacOS' / 'DayVDO', sdk, minimum)
        sign_app(stage, framework, args.signing_identity)
        stage.rename(app)
    report = {'app': str(app), 'configuration': args.configuration, 'sdk': sdk,
              'minimumOS': minimum,
              'isolatedDataDirectory': None if not isolated else (
                  str(args.test_data.resolve()) if args.test_data else f'Application Support/{bundle_id}'),
              'testSuiteRan': args.test, 'updatesEnabled': bool(feed_url),
              'signing': 'Developer ID; not notarized' if args.distribution else 'ad-hoc; not notarized',
              'machO': build_report, 'xcode': run('xcodebuild', '-version', capture=True).strip()}
    (output / f'{app_name}-build.json').write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n')
    print(f'Verified application: {app}')


if __name__ == '__main__':
    main()
