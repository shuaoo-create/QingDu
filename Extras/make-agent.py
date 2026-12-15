#!/usr/bin/env python3
"""Print an optional, user-specific plist. Does not install or load a job."""
import argparse
import plistlib
import sys
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('app', type=Path, help='Location of the installed 晴度.app')
args = parser.parse_args()
executable = args.app.expanduser().resolve() / 'Contents' / 'MacOS' / 'QingDu'
if not executable.is_file():
    parser.error('Expected 晴度.app with Contents/MacOS/QingDu')
# The app checks its own Tokyo-time deadline and only writes overdue reports.
# A periodic trigger avoids assuming a particular local time zone or first launch.
plistlib.dump({
    'Label': 'local.qingdu.daily',
    'LimitLoadToSessionType': 'Aqua',
    'LowPriorityIO': True,
    'ProcessType': 'Background',
    'ProgramArguments': [str(executable), '--report-due'],
    'RunAtLoad': True,
    'StartInterval': 3600
}, sys.stdout.buffer)
