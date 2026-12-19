#!/usr/bin/env bash
#
# find-janky-codecs.sh - list the video files in the current directory that
#                        are NOT encoded with H.264 (AVC) or H.265 (HEVC),
#                        and show the codec each one actually uses.
#
# Prints one line per file: the full (absolute) path, a tab, and the video
# codec, e.g.
#   /home/jay/Videos/old film.avi<TAB>MPEG-4 Part 2 (DivX)
# On a terminal the file name part of the path is shown in light cyan and
# the codec in yellow; when the output goes to a file or a pipe the lines
# are plain. Use -c to get colour anyway (e.g. when piping into `less -R`,
# or in a window that isn't detected as a terminal). Set NO_COLOR to turn
# the colour off (https://no-color.org).
#
# Usage:
#   find-janky-codecs.sh [-r] [-0] [-c]
#
# Options:
#   -r   Also look in subdirectories (recursive).
#   -0   Print only the paths, each ended with a NUL byte instead of a
#        newline, for use with `xargs -0` or `while IFS= read -r -d ''`
#        when names may contain newlines. The codec is left out so the
#        output is plain file names that other commands can use directly.
#        -0 output is never coloured.
#   -c   Always use colour, even when the output is not a terminal.
#        CLICOLOR_FORCE=1 or FORCE_COLOR=1 in the environment do the same.
#   -h   Show usage.
#
# A file counts as a video when its extension is one of VIDEO_EXTS below
# (checked case-insensitively). Symbolic links to video files are included;
# links to folders are not followed with -r. Paths are listed in name order.
# A file is listed when its first video track (the one codecs.sh reports)
# is in any format other than AVC (H.264) or HEVC (H.265): for example
# MPEG-2, MPEG-4 Part 2 (DivX/Xvid), VP8, VP9, AV1, VC-1, ProRes or WMV.
# The codec is shown with the same name codecs.sh uses. Files with no video
# track (e.g. audio-only files), and files mediainfo can't read, are not
# listed.
#
# Exit codes (like grep):
#   0  at least one file with another codec was found
#   1  no such files were found
#   2  bad command-line usage, or a folder could not be read (any files
#      that were found are still listed)
#   3  mediainfo is not installed
#
# Requires: bash 4.4+ (for mapfile -d), find, sort, mediainfo.
#
# How the script works:
#   1. Read the options and check that mediainfo is installed.
#   2. Ask `find` for every file whose extension is a video extension, the
#      same way scan-videos.sh does.
#   3. For each one, ask mediainfo for the first video track's format (plus
#      the fields codecs.sh uses to name it), and if it is neither AVC nor
#      HEVC, print the file's full path and the codec's common name.
#
# Design choices, in short:
#   - "Janky" here means "not H.264 or H.265": those two play almost
#     everywhere (TVs, phones, browsers, hardware decoders), so anything else
#     is a candidate for re-encoding. AV1 and VP9 are modern codecs but are
#     still listed, because many older devices can't play them.
#   - It asks mediainfo for just the fields needed to name the codec,
#     instead of running codecs.sh. codecs.sh makes five mediainfo calls and
#     formats every value, which would make a scan of a large folder several
#     times slower. The naming functions (video_name and mpeg4_flavour) are
#     copied from codecs.sh so both scripts name codecs the same way; keep
#     them in step.
#   - A tab separates the path from the codec because a tab almost never
#     appears in file names, while spaces often do, so a script can split
#     each line with `cut -f1` (path) and `cut -f2` (codec).
#   - Videos are recognised by extension first, so non-video files (photos,
#     documents) are never opened. The extension list is kept the same as in
#     scan-videos.sh and the other find-*.sh scripts.
#   - Colour only on a terminal: the escape codes that make the colour would
#     become part of the text for a program reading the output, so piped
#     output is plain, for example:
#       find-janky-codecs.sh -r -0 | xargs -0 du -ch
#     -c is there for the cases where colour is wanted anyway, such as
#     paging with `less -R`. The colour rules are the same as in
#     scan-videos.sh and the other find-*.sh scripts.
#   - Exit codes follow grep (0 found, 1 none, 2 trouble) because the script
#     is a search, so `if find-janky-codecs.sh >/dev/null; then ...` reads
#     naturally. They match the other find-*.sh scripts, and differ from
#     scan-videos.sh, which is a report and exits 1 for any problem.

# Stop on errors (-e), on unset variables (-u), and when any command in a
# pipeline fails (-o pipefail). Places where a failure is expected are
# handled explicitly below.
set -euo pipefail

# Extensions that count as video files, lower case; keep in step with
# scan-videos.sh and the other find-*.sh scripts. `find -iname` matches them
# in any letter case.
VIDEO_EXTS=(mp4 m4v mkv webm avi mov wmv flv mpg mpeg m2v ts m2ts mts vob 3gp ogv divx xvid)

usage() {
    echo "Usage: ${0##*/} [-r] [-0] [-c]" >&2
    exit 2
}

# ----------------------------------------------------------------------------
# Command-line parsing
# ----------------------------------------------------------------------------

# The leading ":" in ":r0ch" makes getopts report unknown options quietly, so
# we can show our own usage message. sep records the output mode: the two
# characters backslash-n for normal lines, or backslash-0 with -0. It is
# kept in the same form as in find-hevc.sh and find-low-resolution.sh; here
# it is only compared, to choose how each file is printed (see below).
recursive=0
sep='\n'
force_colour=0
while getopts ":r0ch" opt; do
    case $opt in
        r) recursive=1 ;;
        0) sep='\0' ;;
        c) force_colour=1 ;;
        *) usage ;;     # -h and any unknown option
    esac
done
shift $((OPTIND - 1))
[[ $# -eq 0 ]] || usage    # it scans the current directory, so it takes no file names

command -v mediainfo >/dev/null || { echo "error: mediainfo is not installed" >&2; exit 3; }

# ----------------------------------------------------------------------------
# Colour
# ----------------------------------------------------------------------------

# Light cyan (ANSI code 96, also called bright cyan) for the file name and
# yellow (ANSI code 33, the same yellow scan-videos.sh uses) for the codec.
# Colour is decided in this order:
#   - never with -0 (that output is for programs, never for reading);
#   - always with -c, CLICOLOR_FORCE or FORCE_COLOR (set and not "0"),
#     for when the output goes through a pipe to something that shows
#     colour, such as `less -R`;
#   - never when NO_COLOR is set, or TERM is "dumb" (a terminal that can't
#     show colour, such as some editor output panes);
#   - otherwise only when standard output is a terminal ([[ -t 1 ]]), so
#     colour codes don't end up in files or in paths another program reads.
use_colour=0
if [[ $sep != '\n' ]]; then
    use_colour=0
elif (( force_colour )) || [[ ${CLICOLOR_FORCE:-0} != 0 || ${FORCE_COLOR:-0} != 0 ]]; then
    use_colour=1
elif [[ -n ${NO_COLOR:-} || ${TERM:-} == dumb ]]; then
    use_colour=0
elif [[ -t 1 ]]; then
    use_colour=1
fi
if (( use_colour )); then
    light_cyan=$'\e[96m'
    yellow=$'\e[33m'
    reset=$'\e[0m'
else
    light_cyan=""
    yellow=""
    reset=""
fi

# ----------------------------------------------------------------------------
# Codec names (copied from codecs.sh; keep in step)
# ----------------------------------------------------------------------------

# mpeg4_flavour CODEC_ID CODEC_ID_HINT ENCODED_LIBRARY
# Say which encoder family an MPEG-4 Part 2 stream comes from: "DivX",
# "Xvid", or nothing if there is no sign of either. The encoder library is
# checked first because it records the program that actually encoded the
# video, while the FourCC can be (and often was) changed afterwards.
mpeg4_flavour() {
    # ${x^^} upper-cases and ${x,,} lower-cases, so the matches below don't
    # depend on how the file spelled them ("divx" vs "DIVX", "XviD" vs "Xvid").
    local id=${1^^} hint=${2,,} lib=${3,,}

    # 1. Encoder library, e.g. "DivX503b1393p" or "XviD0050".
    case $lib in
        *divx*) echo "DivX"; return ;;
        *xvid*) echo "Xvid"; return ;;
    esac

    # 2. FourCC, the four-character codec tag in AVI files.
    case $id in
        DIVX|DX50|DIV[3-6]) echo "DivX"; return ;;   # DIV3-DIV6 are the old "DivX ;-)" FourCCs
        XVID)               echo "Xvid"; return ;;
    esac

    # 3. mediainfo's own hint about the codec ID, e.g. "DivX 4".
    #    If nothing matches, print nothing: the caller then shows no hint.
    case $hint in
        *divx*) echo "DivX" ;;
        *xvid*) echo "Xvid" ;;
    esac
}

# video_name FORMAT FORMAT_VERSION CODEC_ID CODEC_ID_HINT ENCODED_LIBRARY
# Map mediainfo's video format name to the name most people know it by.
video_name() {
    case $1 in
        AVC)             echo "H.264" ;;
        HEVC)            echo "H.265 (HEVC)" ;;
        VVC)             echo "H.266 (VVC)" ;;
        "MPEG Video")    # mediainfo reports both MPEG-1 and MPEG-2 this way
                         case $2 in *1*) echo "MPEG-1" ;; *) echo "MPEG-2" ;; esac ;;
        "MPEG-4 Visual") # Microsoft's early MPEG-4 codecs (FourCC MPG4/MP41, MP42,
                         # MP43) are not real MPEG-4 Part 2 and don't play in
                         # MPEG-4 players, but mediainfo reports them as
                         # "MPEG-4 Visual" too, so they are told apart by FourCC.
                         # DIV3 (DivX 3) is a hacked MP43, but is named DivX
                         # below because that is what people call it.
                         case ${3^^} in
                             MPG4|MP41) echo "MS MPEG-4 v1"; return ;;
                             MP42)      echo "MS MPEG-4 v2"; return ;;
                             MP43)      echo "MS MPEG-4 v3"; return ;;
                         esac
                         # Add the DivX/Xvid hint when there is one, e.g. "MPEG-4 Part 2 (DivX)".
                         # ${flavour:+ ($flavour)} expands to " (DivX)" when flavour
                         # is set and to nothing when it is empty.
                         local flavour
                         flavour=$(mpeg4_flavour "$3" "$4" "$5")
                         echo "MPEG-4 Part 2${flavour:+ ($flavour)}" ;;
        JPEG)            echo "Motion JPEG" ;;     # mediainfo's name for MJPEG video
        *)               echo "$1" ;;              # VP8, VP9, AV1, ProRes, ... are already common names
    esac
}

# ----------------------------------------------------------------------------
# Find the video files
# ----------------------------------------------------------------------------

# Build find's name tests: -iname '*.mp4' -o -iname '*.m4v' -o ...
name_tests=()
for ext in "${VIDEO_EXTS[@]}"; do
    if (( ${#name_tests[@]} )); then    # put "-o" between tests, not before the first
        name_tests+=(-o)
    fi
    name_tests+=(-iname "*.$ext")
done

# Without -r, -maxdepth 1 keeps find in the current directory only.
depth=(-maxdepth 1)
if (( recursive )); then
    depth=()
fi

# The same approach as the other scripts (see the comments in scan-videos.sh
# for more):
# -print0 / sort -z / mapfile -d '' keep names with spaces or newlines
# intact; "-type f -o -type l" includes symbolic links, and links that don't
# lead to a regular file are dropped below. ${depth[@]+"${depth[@]}"}
# expands to nothing when the array is empty, which plain "${depth[@]}"
# can't do under `set -u` on older bash.
mapfile -d '' -t found < <(
    find . ${depth[@]+"${depth[@]}"} \( -type f -o -type l \) \( "${name_tests[@]}" \) -print0 | sort -z
)

# $! is the process substitution above; `wait` returns its exit status, which
# is non-zero when find hit an error such as a folder it can't read (find
# prints the error itself). The scan still goes on, but the exit code will
# be 2 to show the list may be incomplete.
find_failed=0
wait "$!" || find_failed=1

# ----------------------------------------------------------------------------
# Check each file and print the ones that are not H.264 or H.265
# ----------------------------------------------------------------------------

matches=0
for f in ${found[@]+"${found[@]}"}; do
    # [[ -f ]] follows symbolic links: skip broken links and links to folders.
    if [[ ! -f $f ]]; then
        continue
    fi

    # Ask mediainfo for the first video track's Format (e.g. "AVC", "HEVC",
    # "MPEG Video", "VP9") and the fields codecs.sh uses to give it a common
    # name: Format_Version (MPEG-1 or MPEG-2), and CodecID, CodecID_Hint and
    # Encoded_Library (DivX or Xvid). The fields are separated by "|", as in
    # codecs.sh, and head -n1 keeps the first video track, as codecs.sh does.
    # A file mediainfo can't read, or one with no video track, gives no
    # output, so it is simply not listed. 2>/dev/null hides mediainfo's own
    # messages about such files, because this script's output is meant to be
    # only the list; `|| true` stops `set -e` from ending the scan if
    # mediainfo fails on a damaged file. Paths start with "./", so a name
    # beginning with "-" can't be taken as an option.
    info=$(mediainfo --Inform='Video;%Format%|%Format_Version%|%CodecID%|%CodecID_Hint%|%Encoded_Library%\n' -- "$f" 2>/dev/null | head -n1) || true
    IFS='|' read -r fmt ver codecid hint lib <<< "$info"

    # Skip files with no video format (not readable, or no video track), and
    # files that are already H.264 (mediainfo: "AVC") or H.265 ("HEVC").
    # These are mediainfo's exact names for the two formats, so an exact
    # match is used; profiles such as "High" or "Main 10" are separate
    # fields and don't affect it.
    if [[ -z $fmt || $fmt == AVC || $fmt == HEVC ]]; then
        continue
    fi
    codec=$(video_name "$fmt" "$ver" "$codecid" "$hint" "$lib")

    # Build the full path from the current directory and the path find gave
    # ("./name" or "./sub/name"). ${PWD%/} drops the trailing "/" when the
    # current directory is "/" itself, so the result never starts with "//".
    # Then split it at the last "/": ${path%/*} is the folder and ${path##*/}
    # the file name, which is wrapped in the colour codes (empty when colour
    # is off, so the path is printed unchanged).
    # The parts are passed as %s arguments, so printf prints them exactly as
    # they are (a "%" or "\" in a file name is not treated specially).
    # With -0 only the path is printed, ended with a NUL byte, so the output
    # can go straight to `xargs -0`. Otherwise the line is the path, a tab,
    # and the codec in yellow.
    path=${PWD%/}/${f#./}
    if [[ $sep == '\0' ]]; then
        printf '%s\0' "$path"
    else
        printf '%s/%s%s%s\t%s%s%s\n' "${path%/*}" "$light_cyan" "${path##*/}" "$reset" \
            "$yellow" "$codec" "$reset"
    fi
    matches=$(( matches + 1 ))
done

if (( find_failed )); then
    exit 2
fi
if (( matches == 0 )); then
    exit 1
fi
exit 0
