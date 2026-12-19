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
#   scan-videos.sh [-r] [-p]
#
# Options:
#   -r   Also look in subdirectories (recursive).
#   -p   Passed on to codecs.sh: print only values, without labels.
#   -h   Show usage.
#
# A file counts as a video when its extension is one of VIDEO_EXTS below
# (checked case-insensitively, so "MOVIE.MKV" counts). Files are listed in
# name order. Symbolic links to video files are included too; links to
# folders are not followed with -r.
#
# Colours are used only when output goes to a terminal, so the
# colour codes don't end up in files or pipes. Set NO_COLOR to turn the
# colour off (https://no-color.org).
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
# Requires: bash 4.4+ (for mapfile -d), find, sort, and what codecs.sh needs (mediainfo).

set -euo pipefail

# Extensions that count as video files, lower case.
VIDEO_EXTS=(mp4 m4v mkv webm avi mov wmv flv mpg mpeg m2v ts m2ts mts vob 3gp ogv divx xvid)

usage() {
    echo "Usage: ${0##*/} [-r] [-p]" >&2
    exit 2
}

recursive=0
codecs_args=()
while getopts ":rph" opt; do
    case $opt in
        r) recursive=1 ;;
        p) codecs_args+=(-p) ;;
        *) usage ;;     # -h and any unknown option
    esac
done
shift $((OPTIND - 1))
[[ $# -eq 0 ]] || usage

# Find codecs.sh next to this script. ${BASH_SOURCE[0]} is this script's
# path; cd + pwd turns its directory into an absolute path.
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
codecs=$script_dir/codecs.sh
[[ -f $codecs ]] || { echo "error: codecs.sh not found in $script_dir" >&2; exit 3; }

# ANSI colours when writing to a terminal and NO_COLOR is unset; plain otherwise.
if [[ -t 1 && -z ${NO_COLOR:-} ]]; then
    bright_cyan=$'\e[96m'
    yellow=$'\e[33m'
    reset=$'\e[0m'
else
    bright_cyan=""
    yellow=""
    reset=""
fi

# Build find's name tests: -iname '*.mp4' -o -iname '*.mkv' -o ...
name_tests=()
for ext in "${VIDEO_EXTS[@]}"; do
    (( ${#name_tests[@]} )) && name_tests+=(-o)
    name_tests+=(-iname "*.$ext")
done

depth=(-maxdepth 1)
(( recursive )) && depth=()

# -print0 / sort -z / mapfile -d '' keep names with spaces or newlines intact.
# Paths come out as "./name"; the "./" is removed when printing.
# "-type f -o -type l" also picks up symbolic links; links that don't point
# to a regular file (broken links, links to folders) are dropped below.
mapfile -d '' -t found < <(
    find . ${depth[@]+"${depth[@]}"} \( -type f -o -type l \) \( "${name_tests[@]}" \) -print0 | sort -z
)
# $! is the process substitution above. Its exit status is non-zero when find
# hit an error, such as a subfolder it can't read (find prints the error
# itself); remember that so the script exits 1 at the end.
status=0
wait "$!" || status=1

videos=()
for f in ${found[@]+"${found[@]}"}; do
    [[ -f $f ]] && videos+=("$f")    # -f follows links: keep only real files
done

if (( ${#videos[@]} == 0 )); then
    echo "No video files found in $PWD" >&2
    exit 1
fi

# show TEXT
# Print TEXT as is, unless it contains control characters such as a newline,
# which would break the one-line layout; then print it in bash's $'...'
# quoting, e.g. $'new\nline.mkv'.
show() {
    if [[ $1 == *[[:cntrl:]]* ]]; then
        printf '%q' "$1"
    else
        printf '%s' "$1"
    fi
}

for f in "${videos[@]}"; do
    # File name, then the absolute path of its folder. ${f%/*} is "." for a
    # file in the current directory, or e.g. "./sub" with -r. ${PWD%/} drops
    # the trailing "/" when the current directory is "/", to avoid "//sub".
    dir=${f%/*}
    if [[ $dir == . ]]; then
        folder=$PWD
    else
        folder=${PWD%/}/${dir#./}
    fi
    printf '%s%s%s\n' "$bright_cyan" "$(show "${f##*/}")" "$reset"
    printf '%s%s%s\n' "$yellow" "$(show "$folder")" "$reset"
    # Don't stop the scan if one file fails; codecs.sh prints its own error.
    bash "$codecs" ${codecs_args[@]+"${codecs_args[@]}"} -- "$f" || status=1
    echo
done
exit "$status"
