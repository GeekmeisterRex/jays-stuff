#!/usr/bin/env bash
#
# find-low-resolution.sh - list the video files in the current directory
#                          whose resolution is lower than 720p.
#
# Prints one full (absolute) path per line and nothing else, so the output
# can be read by people or passed straight to other commands. On a terminal
# the file name part of each path is shown in light cyan so it stands out
# from the folder part; when the output goes to a file or a pipe, or with
# -0, the paths are plain. Use -c to get colour anyway (e.g. when piping
# into `less -R`, or in a window that isn't detected as a terminal). Set
# NO_COLOR to turn the colour off (https://no-color.org).
#
# Usage:
#   find-low-resolution.sh [-r] [-0] [-c]
#
# Options:
#   -r   Also look in subdirectories (recursive).
#   -0   End each path with a NUL byte instead of a newline, for use with
#        `xargs -0` or `while IFS= read -r -d ''` when names may contain
#        newlines. -0 output is never coloured.
#   -c   Always colour the file names, even when the output is not a
#        terminal. CLICOLOR_FORCE=1 or FORCE_COLOR=1 in the environment do
#        the same.
#   -h   Show usage.
#
# A file counts as a video when its extension is one of VIDEO_EXTS below
# (checked case-insensitively). Symbolic links to video files are included;
# links to folders are not followed with -r. Paths are listed in name order.
# A file is listed when its first video track (the one codecs.sh reports) is
# narrower than 1200 pixels AND shorter than 720 pixels. Those are the same
# limits codecs.sh uses to call a video "720p", so the files listed here are
# exactly the ones codecs.sh would name 576p, 480p, 360p and so on (or the
# interlaced 576i, 480i). Letterboxed or cropped HD video, such as 1280x534,
# counts as 720p there and so is not listed. Files whose size mediainfo can't
# read, and audio-only files, are not listed.
#
# Exit codes (like grep):
#   0  at least one low-resolution file was found
#   1  no low-resolution files were found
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
#   3. For each one, ask mediainfo for the width and height of the first
#      video track, and print the file's full path if it is below 720p.
#
# Design choices, in short:
#   - It asks mediainfo for just two fields (width and height) instead of
#     running codecs.sh. codecs.sh makes five mediainfo calls and formats
#     every value, which would make a scan of a large folder several times
#     slower, and the script would then have to work the size back out of
#     codecs.sh's text. It applies the same 720p limits as codecs.sh, so the
#     two agree on which files are below 720p.
#   - Width is checked as well as height, as in codecs.sh, so a film
#     cropped to a wide shape (e.g. 1280x534) still counts as 720p rather
#     than being listed as low resolution.
#   - Videos are recognised by extension first, so non-video files (photos,
#     documents) are never opened. The extension list is kept the same as in
#     scan-videos.sh and the other find-*.sh scripts.
#   - Colour only on a terminal: the escape codes that make the colour would
#     become part of the path for a program reading the output, so piped
#     output is plain paths with no headings, for example:
#       find-low-resolution.sh -r -0 | xargs -0 du -ch
#     -c is there for the cases where colour is wanted anyway, such as
#     paging with `less -R`. The colour rules are the same as in
#     scan-videos.sh and the other find-*.sh scripts.
#   - Exit codes follow grep (0 found, 1 none, 2 trouble) because the script
#     is a search, so `if find-low-resolution.sh >/dev/null; then ...` reads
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
# we can show our own usage message. The output separator is kept in a
# variable so the printing code is the same for both modes. It holds the
# two characters backslash-n or backslash-0, which printf turns into a
# newline or a NUL byte when it is part of printf's format (see below).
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

# Light cyan (ANSI code 96, also called bright cyan) for the file name.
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
    reset=$'\e[0m'
else
    light_cyan=""
    reset=""
fi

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

# The same approach as scan-videos.sh and find-hevc.sh (see the comments in
# scan-videos.sh for more):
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
# Check each file and print the ones below 720p
# ----------------------------------------------------------------------------

matches=0
for f in ${found[@]+"${found[@]}"}; do
    # [[ -f ]] follows symbolic links: skip broken links and links to folders.
    if [[ ! -f $f ]]; then
        continue
    fi

    # Ask mediainfo for the width and height of each video track and keep
    # the first (head -n1), as codecs.sh does; a file with several video
    # tracks is judged by its main one. mediainfo gives both in pixels, as
    # whole numbers. This is a single quick mediainfo call per file.
    # A file mediainfo can't read, or one with no video track, gives no
    # output, so it is simply not listed. 2>/dev/null hides mediainfo's own
    # messages about such files, because this script's output is meant to be
    # only paths; `|| true` stops `set -e` from ending the scan if mediainfo
    # fails on a damaged file. Paths start with "./", so a name beginning
    # with "-" can't be taken as an option.
    # The template asks for "width|height" on one line, e.g. "1280|720",
    # with "|" between the two numbers as in codecs.sh.
    size=$(mediainfo --Inform='Video;%Width%|%Height%\n' -- "$f" 2>/dev/null | head -n1) || true
    # Split "width|height" with parameter expansion rather than `read` or
    # `cut`, which avoids starting another process for every file:
    # ${size%%|*} removes the first "|" and everything after it, leaving the
    # width; ${size##*|} removes everything up to the last "|", leaving the
    # height. With no output both are empty, and the check below skips them.
    w=${size%%|*}
    h=${size##*|}

    # Skip the file unless both values are whole numbers: an empty or odd
    # value means the size is unknown, and an unknown size shouldn't be
    # reported as low resolution. Checking also keeps bash's arithmetic
    # below from seeing anything that isn't a plain number.
    if [[ ! $w =~ ^[0-9]+$ || ! $h =~ ^[0-9]+$ ]]; then
        continue
    fi

    # Below 720p means codecs.sh would NOT call it 720p or higher. codecs.sh
    # calls a video 720p when it is at least 1200 pixels wide or at least
    # 720 high, so below 720p is narrower than 1200 and shorter than 720.
    # 1200 rather than 1280 lets slightly cropped 720p video (e.g. 1248 wide)
    # still count as 720p. The sizes are the stored frame size; a phone video
    # recorded upright is stored as e.g. 1920x1080 with a "rotate" flag, so
    # it is judged by that size, just as codecs.sh reports it.
    # Keep these numbers in step with resolution_name in codecs.sh.
    if (( w >= 1200 || h >= 720 )); then
        continue
    fi

    # Build the full path from the current directory and the path find gave
    # ("./name" or "./sub/name"). ${PWD%/} drops the trailing "/" when the
    # current directory is "/" itself, so the result never starts with "//".
    # Then split it at the last "/": ${path%/*} is the folder and ${path##*/}
    # the file name, which is wrapped in the colour codes (empty when colour
    # is off, so the path is printed unchanged).
    # The parts are passed as %s arguments, so printf prints them exactly as
    # they are (a "%" or "\" in a file name is not treated specially). Only
    # $sep is part of the format, so that printf turns it into a newline, or
    # a NUL byte with -0.
    path=${PWD%/}/${f#./}
    printf "%s/%s%s%s$sep" "${path%/*}" "$light_cyan" "${path##*/}" "$reset"
    matches=$(( matches + 1 ))
done

if (( find_failed )); then
    exit 2
fi
if (( matches == 0 )); then
    exit 1
fi
exit 0
