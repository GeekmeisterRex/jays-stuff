#!/usr/bin/env bash
#
# find-hevc.sh - list the video files in the current directory that are
#                encoded with H.265 (HEVC).
#
# Prints one full (absolute) path per line and nothing else, so the output
# can be read by people or passed straight to other commands. On a terminal
# the file name part of each path is shown in light cyan so it stands out
# from the folder part; when the output goes to a file or a pipe, or with
# -0, the paths are plain. Set NO_COLOR to turn the colour off
# (https://no-color.org).
#
# Usage:
#   find-hevc.sh [-r] [-0]
#
# Options:
#   -r   Also look in subdirectories (recursive).
#   -0   End each path with a NUL byte instead of a newline, for use with
#        `xargs -0` or `while IFS= read -r -d ''` when names may contain
#        newlines.
#   -h   Show usage.
#
# A file counts as a video when its extension is one of VIDEO_EXTS below
# (checked case-insensitively). Symbolic links to video files are included;
# links to folders are not followed with -r. Paths are listed in name order.
# A file is listed when its first video track is HEVC, the same track
# codecs.sh reports.
#
# Exit codes (like grep):
#   0  at least one HEVC file was found
#   1  no HEVC files were found
#   2  bad command-line usage, or a folder could not be read (any HEVC
#      files that were found are still listed)
#   3  mediainfo is not installed
#
# Requires: bash 4.4+ (for mapfile -d), find, sort, mediainfo.
#
# How the script works:
#   1. Read the options and check that mediainfo is installed.
#   2. Ask `find` for every file whose extension is a video extension, the
#      same way scan-videos.sh does.
#   3. For each one, ask mediainfo for the format of the first video track,
#      and print the file's full path if it is HEVC.
#
# Design choices, in short:
#   - It asks mediainfo for just one field (the video format) instead of
#     running codecs.sh. codecs.sh makes five mediainfo calls and formats
#     every value, which would make a scan of a large folder several times
#     slower, and the script would then have to pick "H.265 (HEVC)" back out
#     of codecs.sh's text. Both read the same mediainfo field, Video Format,
#     so they agree on which files are HEVC.
#   - Videos are recognised by extension first, so non-video files (photos,
#     documents) are never opened. The extension list is kept the same as in
#     scan-videos.sh.
#   - Colour only on a terminal: the escape codes that make the colour would
#     become part of the path for a program reading the output, so piped
#     output is plain paths with no headings, for example:
#       find-hevc.sh -r -0 | xargs -0 du -ch

# Stop on errors (-e), on unset variables (-u), and when any command in a
# pipeline fails (-o pipefail). Places where a failure is expected are
# handled explicitly below.
set -euo pipefail

# Extensions that count as video files, lower case; keep in step with
# scan-videos.sh. `find -iname` matches them in any letter case.
VIDEO_EXTS=(mp4 m4v mkv webm avi mov wmv flv mpg mpeg m2v ts m2ts mts vob 3gp ogv divx xvid)

usage() {
    echo "Usage: ${0##*/} [-r] [-0]" >&2
    exit 2
}

# ----------------------------------------------------------------------------
# Command-line parsing
# ----------------------------------------------------------------------------

# The leading ":" in ":r0h" makes getopts report unknown options quietly, so
# we can show our own usage message. The output separator is kept in a
# variable so the printing code is the same for both modes.
recursive=0
sep='\n'
while getopts ":r0h" opt; do
    case $opt in
        r) recursive=1 ;;
        0) sep='\0' ;;
        *) usage ;;     # -h and any unknown option
    esac
done
shift $((OPTIND - 1))
[[ $# -eq 0 ]] || usage    # it scans the current directory, so it takes no file names

command -v mediainfo >/dev/null || { echo "error: mediainfo is not installed" >&2; exit 3; }

# ----------------------------------------------------------------------------
# Colour
# ----------------------------------------------------------------------------

# Light cyan (ANSI code 96, also called bright cyan) for the file name, but
# only when standard output is a terminal ([[ -t 1 ]]), NO_COLOR is unset,
# and -0 wasn't given (-0 output is for programs, never for reading).
if [[ -t 1 && -z ${NO_COLOR:-} && $sep == '\n' ]]; then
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

# The same approach as scan-videos.sh (see the comments there for more):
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
# Check each file and print the HEVC ones
# ----------------------------------------------------------------------------

matches=0
for f in ${found[@]+"${found[@]}"}; do
    # [[ -f ]] follows symbolic links: skip broken links and links to folders.
    if [[ ! -f $f ]]; then
        continue
    fi

    # Ask mediainfo for the format of each video track and keep the first.
    # mediainfo reports H.265 as "HEVC". A file mediainfo can't read gives no
    # output, so it is simply not listed; `|| true` stops `set -e` from
    # ending the scan if mediainfo fails on a damaged file. Paths start with
    # "./", so a name beginning with "-" can't be taken as an option.
    fmt=$(mediainfo --Inform='Video;%Format%\n' -- "$f" 2>/dev/null | head -n1) || true
    if [[ $fmt != HEVC ]]; then
        continue
    fi

    # Build the full path from the current directory and the path find gave
    # ("./name" or "./sub/name"). ${PWD%/} drops the trailing "/" when the
    # current directory is "/" itself, so the result never starts with "//".
    # Then split it at the last "/": ${path%/*} is the folder and ${path##*/}
    # the file name, which is wrapped in the colour codes (empty when colour
    # is off, so the path is printed unchanged).
    # printf '%s' prints each part exactly as it is, and $sep adds a newline,
    # or a NUL byte with -0.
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
