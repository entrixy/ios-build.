#!/usr/bin/env python3
"""Fail before compiling with an SDK App Store Connect no longer accepts."""
import re
import subprocess


def verify(xcode, sdk):
    match = re.search(r'Xcode (\d+)\.(\d+)', xcode)
    if not match or tuple(map(int, match.groups())) < (26, 2):
        raise RuntimeError('This project requires Xcode 26.2 or later')
    if int(sdk.strip().split('.')[0]) < 26:
        raise RuntimeError('App Store upload requires iOS SDK 26 or later')


if __name__ == '__main__':
    verify(subprocess.check_output(['xcodebuild', '-version'], text=True),
           subprocess.check_output(['xcrun', '--sdk', 'iphoneos', '--show-sdk-version'], text=True))
    print('Apple upload toolchain requirement passed: Xcode >=26.2, iOS SDK >=26')
