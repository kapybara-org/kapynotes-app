"""The snap's share/doc/kapynotes/SOURCE, from the tarball's.

    source_notice.py <tarball SOURCE> <pulseaudio-utils version> <out>

The snap keeps what the tarball's notice says about the app and its ffmpeg,
whose source is the archive published beside the tarball. It leaves out the
libraries bundled_sources.txt lists, which the snap takes from the gnome
platform snap instead, and with them the tarball's GPL-3 paragraph, and adds
the pactl it stages from Ubuntu.
"""

import re
import sys

source, pulse, out = sys.argv[1:4]
text = open(source, encoding="utf-8").read()

title, rest = text.split("\n", 1)
tarball = title.removeprefix("Source code for ")
own = "\n\n".join(rest.strip().split("\n\n")[:2])
addresses = re.findall(r"^  (https://\S+-source\.tar)$", text, re.M)
entries = re.findall(r"^  kapynotes/(\S+)\n      (.+)$", text, re.M)
kept = [(path, what) for path, what in entries if path.startswith("libexec/")]
if not kept or not addresses:
    sys.exit("source_notice.py: no libexec/ entry or source archive in " + source)

lines = [
    f"Source code for the kapy-notes snap, made from {tarball}",
    "",
    own,
    "",
    "The snap also contains the programs below, which are licensed under the",
    "GNU Lesser General Public License (LGPL). The complete corresponding",
    "source of those from the tar.gz, at the versions built into it and with",
    "the scripts and flags that built them, is one archive published beside",
    "the tar.gz, at either of these addresses:",
    "",
    *(f"  {address}" for address in addresses),
    "",
]
for path, what in kept:
    lines += [f"  lib/kapynotes/{path}", f"      {what}"]
lines += [
    "",
    "pactl is Ubuntu 24.04's, with its copyright file in",
    "usr/share/doc/pulseaudio-utils/. Its source is Ubuntu's, at",
    f"https://launchpad.net/ubuntu/+source/pulseaudio/{pulse}",
    "",
    "  usr/bin/pactl",
    f"      Ubuntu's pulseaudio {pulse}; LGPL-2.1+",
    "",
    "The tray and secret storage libraries that the tar.gz bundles are not in",
    "the snap: it uses the gnome-46-2404 platform snap's, which come with that",
    "snap's own notices. The snap is distributed under the Apache License,",
    "Version 2.0, in LICENSE beside this file. The GNU LGPL versions 2.1 and 3",
    "are in LGPL-2.1 and LGPL-3.",
    "",
]
open(out, "w", encoding="utf-8").write("\n".join(lines))
