#!/usr/bin/env bash
#
# scan-videos.sh - run codecs.sh on every video file in the current directory.
#
# For each video file, prints its name in bright cyan, the folder it is in
# (an absolute path) in yellow on the line below, then the summary that
# codecs.sh gives for it, then a blank line. Without -r the folder is always
# the current directory; with -r it is the subfolder holding the file.
#
# Usage:
#   scan-videos.sh [-r] [-p] [-c]
#
# Options:
#   -r   Also look in subdirectories (recursive).
#   -p   Passed on to codecs.sh: print only values, without labels.
#   -c   Always use colour, even when the output is not a terminal (e.g.
#        when piping into `less -R`). CLICOLOR_FORCE=1 or FORCE_COLOR=1 in
#        the environment do the same.
#   -h   Show usage.
#
# A file counts as a video when its extension is one of VIDEO_EXTS below
# (checked case-insensitively, so "MOVIE.MKV" counts). Files are listed in
# name order. Symbolic links to video files are included too; links to
# folders are not followed with -r.
#
# Colours are used only when output goes to a terminal, so the
# colour codes don't end up in files or pipes. Use -c to get colour anyway.
# Set NO_COLOR to turn the colour off (https://no-color.org); TERM=dumb also
# turns it off. These rules are the same in find-hevc.sh and
# find-low-resolution.sh.
#
# codecs.sh is looked up in the same directory as this script, so the two
# files must be kept together.
#
# Exit codes:
#   0  every video was summarised
#   1  no video files were found, codecs.sh failed for at least one file, or
#      a folder could not be read (the scan still carries on with the rest)
#   2  bad command-line usage
#   3  codecs.sh could not be found next to this script
#
# Requires: bash 4.4+ (for mapfile -d), find, sort, and what codecs.sh needs
# (mediainfo).
#
# How the script works:
#   1. Read the options and find codecs.sh.
#   2. Decide whether to use colours.
#   3. Ask `find` for every file whose extension is a video extension.
#   4. Keep only entries that are (or link to) real files.
#   5. For each one, print the name and folder, then run codecs.sh on it.
#
# Design choices, in short:
#   - Videos are recognised by extension rather than by opening every file
#     with mediainfo. Checking a name is instant, while opening thousands of
#     non-video files (photos, documents) in a big folder would be slow. The
#     cost is that a video with an unusual or missing extension is missed;
#     add its extension to VIDEO_EXTS if that matters.
#   - The script calls codecs.sh instead of repeating its logic, so the two
#     can never disagree about how a file is described.
#   - It keeps going when one file fails and reports the failure through the
#     exit code at the end. One damaged file shouldn't hide the rest of the
#     folder.

# Stop on errors (-e), on unset variables (-u), and when any command in a
# pipeline fails (-o pipefail). Places where a failure is expected are
# handled explicitly below (with `|| status=1` or an `if`).
set -euo pipefail

# Extensions that count as video files, lower case; keep in step with
# find-hevc.sh and find-low-resolution.sh. `find -iname` matches them in
# any letter case, so ".MKV" and ".Mp4" count too.
VIDEO_EXTS=(mp4 m4v mkv webm avi mov wmv flv mpg mpeg m2v ts m2ts mts vob 3gp ogv divx xvid)

usage() {
    echo "Usage: ${0##*/} [-r] [-p] [-c]" >&2
    exit 2
}

# ----------------------------------------------------------------------------
# Command-line parsing
# ----------------------------------------------------------------------------

# getopts is bash's built-in option parser. The leading ":" in ":rpch" makes
# it report unknown options to us quietly, so we can show our own usage
# message.
# codecs_args is an array, not a string, so that an option is passed on as
# exactly one argument whatever it contains.
recursive=0
force_colour=0
codecs_args=()
while getopts ":rpch" opt; do
    case $opt in
        r) recursive=1 ;;
        p) codecs_args+=(-p) ;;
        c) force_colour=1 ;;
        *) usage ;;     # -h and any unknown option
    esac
done
shift $((OPTIND - 1))
[[ $# -eq 0 ]] || usage    # the script scans the current directory, so it takes no file names

# ----------------------------------------------------------------------------
# Locate codecs.sh
# ----------------------------------------------------------------------------

# Find codecs.sh next to this script rather than on $PATH, so the two copies
# that belong together are always used together, wherever the folder lives.
# ${BASH_SOURCE[0]} is this script's own path (it is correct even when the
# script is run as ../video-info/scan-videos.sh); cd + pwd turns its folder
# into an absolute path. "--" stops a folder name that starts with "-" from
# being read as an option.
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
codecs=$script_dir/codecs.sh
[[ -f $codecs ]] || { echo "error: codecs.sh not found in $script_dir" >&2; exit 3; }

# ----------------------------------------------------------------------------
# Colours
# ----------------------------------------------------------------------------

# Colours are ANSI escape codes: \e[96m is bright cyan, \e[33m is yellow and
# \e[0m resets to normal. They are written straight into the output, so they
# would appear as junk like "^[[96m" in a file or confuse a program reading
# the output. [[ -t 1 ]] is true only when standard output (file descriptor
# 1) is a terminal, so colour is used only when a person is looking at it.
# NO_COLOR is a common convention for turning colour off everywhere, and
# TERM=dumb marks a terminal that can't show colour (some editor panes).
# -c, CLICOLOR_FORCE or FORCE_COLOR (set and not "0") force colour on, for
# output that goes through a pipe to something that shows colour, such as
# `less -R`. The order of the checks is the same as in find-hevc.sh and
# find-low-resolution.sh.
use_colour=0
if (( force_colour )) || [[ ${CLICOLOR_FORCE:-0} != 0 || ${FORCE_COLOR:-0} != 0 ]]; then
    use_colour=1
elif [[ -n ${NO_COLOR:-} || ${TERM:-} == dumb ]]; then
    use_colour=0
elif [[ -t 1 ]]; then
    use_colour=1
fi
if (( use_colour )); then
    bright_cyan=$'\e[96m'
    yellow=$'\e[33m'
    reset=$'\e[0m'
else
    bright_cyan=""
    yellow=""
    reset=""
fi

# ----------------------------------------------------------------------------
# Find the video files
# ----------------------------------------------------------------------------

# Build find's name tests from VIDEO_EXTS:
#   -iname '*.mp4' -o -iname '*.m4v' -o ... -iname '*.xvid'
# -iname is find's case-insensitive name match and -o means "or". Building
# the list in an array keeps VIDEO_EXTS as the one place to add an extension.
name_tests=()
for ext in "${VIDEO_EXTS[@]}"; do
    if (( ${#name_tests[@]} )); then    # put "-o" between tests, not before the first
        name_tests+=(-o)
    fi
    name_tests+=(-iname "*.$ext")
done

# Without -r, -maxdepth 1 keeps find in the current directory only. With -r
# the array is empty, so find descends into every subfolder.
depth=(-maxdepth 1)
if (( recursive )); then
    depth=()
fi

# Why find rather than a glob such as *.mp4:
#   - one find call handles every extension, any letter case, and -r;
#   - globs that match nothing need extra shell options (nullglob) to behave.
#
# Why -print0 / sort -z / mapfile -d '':
#   File names may contain spaces, quotes or even newlines. -print0 ends each
#   name with a NUL byte (the one character a file name can't contain),
#   sort -z sorts NUL-separated names, and mapfile -d '' splits on NUL into
#   the array `found`. Splitting on newlines or spaces instead would break
#   such names into pieces.
#
# Why "-type f -o -type l":
#   -type f matches regular files only, which would skip symbolic links to
#   videos. -type l adds the links; the loop below then drops links that
#   point to something other than a file (a folder, or nothing at all).
#   find's GNU-only -xtype could do this in one step, but this way also works
#   with the BSD find on macOS.
#
# ${depth[@]+"${depth[@]}"} expands to the array's items, or to nothing when
# it is empty. A plain "${depth[@]}" would stop the script under `set -u` on
# bash before 4.4 (and is used the same way throughout for safety).
#
# Paths come out as "./name" or "./sub/name"; the "./" is removed when
# printing. Starting every path with "./" also means a file called "-x.mp4"
# can't be mistaken for an option by codecs.sh.
mapfile -d '' -t found < <(
    find . ${depth[@]+"${depth[@]}"} \( -type f -o -type l \) \( "${name_tests[@]}" \) -print0 | sort -z
)

# `< <(...)` (process substitution) runs find in the background and feeds its
# output to mapfile. It is used instead of `find | mapfile` because each part
# of a pipeline runs in a subshell, so the array would be lost when the
# pipeline ends. The catch is that bash doesn't report the background job's
# exit status on its own. $! holds its process ID, and `wait` returns its
# status: non-zero when find hit an error, such as a subfolder it can't read
# (find prints that error itself). The scan carries on, but the script will
# exit 1 at the end.
status=0
wait "$!" || status=1

# Keep only entries that are files. [[ -f ]] follows symbolic links, so a link
# to a video passes, while broken links and links to folders do not.
videos=()
for f in ${found[@]+"${found[@]}"}; do
    if [[ -f $f ]]; then
        videos+=("$f")
    fi
done

if (( ${#videos[@]} == 0 )); then
    echo "No video files found in $PWD" >&2
    exit 1
fi

# ----------------------------------------------------------------------------
# Print each video's name, folder and summary
# ----------------------------------------------------------------------------

# show TEXT
# Print TEXT as is, unless it contains control characters such as a newline,
# which would break the one-line layout; then print it in bash's $'...'
# quoting, e.g. $'new\nline.mkv'. Ordinary names, including ones with spaces
# or accents, are printed unchanged so they stay easy to read and copy.
show() {
    if [[ $1 == *[[:cntrl:]]* ]]; then
        printf '%q' "$1"
    else
        printf '%s' "$1"
    fi
}

for f in "${videos[@]}"; do
    # Work out the absolute path of the file's folder. ${f%/*} removes the
    # last "/" and everything after it, leaving "." for a file in the current
    # directory or e.g. "./sub" with -r. $PWD is the current directory as an
    # absolute path; ${PWD%/} drops its trailing "/" when it is "/" itself, so
    # the result is "/sub" and not "//sub". This uses string operations
    # instead of running `realpath` for each file, which is faster and also
    # keeps symbolic-link folder names as the user sees them.
    dir=${f%/*}
    if [[ $dir == . ]]; then
        folder=$PWD
    else
        folder=${PWD%/}/${dir#./}
    fi

    # ${f##*/} removes everything up to the last "/", leaving the file name.
    # printf is used rather than echo because echo can treat a name starting
    # with "-" as an option or interpret backslashes in it.
    printf '%s%s%s\n' "$bright_cyan" "$(show "${f##*/}")" "$reset"
    printf '%s%s%s\n' "$yellow" "$(show "$folder")" "$reset"

    # codecs.sh is run with `bash` so it works even if it lost its execute
    # permission (e.g. after a download). "--" marks the end of options.
    # `|| status=1` notes a failure without stopping the scan; codecs.sh
    # prints its own error message for that file.
    bash "$codecs" ${codecs_args[@]+"${codecs_args[@]}"} -- "$f" || status=1
    echo    # blank line between files
done
exit "$status"
