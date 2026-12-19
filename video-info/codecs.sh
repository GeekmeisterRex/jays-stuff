#!/usr/bin/env bash
#
# codecs.sh - summarise a video file's codecs, resolution, bitrates, length,
#             size and HDR type, plus its English subtitles and chapters
#             when it has them.
#
# Uses mediainfo (https://mediaarea.net/en/MediaInfo) as the backend: the
# script only asks mediainfo for raw fields and turns them into the names
# people normally use ("H.264" rather than "AVC", "1080p" rather than
# "1920x1080", and so on).
#
# Usage:
#   codecs.sh [-p] FILE
#
# Options:
#   -p   Plain output: print only the values, without the "Label:" prefixes.
#        Handy when another script reads the output line by line.
#   -h   Show usage.
#
# Output, one item per line, always in this order (lines 9 and 10 only when
# they apply):
#   1. Video codec      e.g. H.264, H.265 (HEVC), VP9, AV1, MPEG-2,
#                       MPEG-4 Part 2 (DivX)
#   2. Audio codec      e.g. AAC, Dolby Digital (AC-3), MP3, Opus
#   3. Resolution       e.g. 4K (3840x2160), 1080p (1920x1080), 576i (720x576)
#   4. Video bitrate    e.g. 4.0 Mb/s
#   5. Audio bitrate    e.g. 192 kb/s
#   6. Duration         H:MM:SS, e.g. 1:42:07
#   7. File size        e.g. 1.4 GiB, 589 KiB
#   8. HDR              e.g. HDR10, HDR10+, Dolby Vision, HLG,
#                       "Dolby Vision, HDR10", or "No (SDR)"
#   9. Subtitles        English subtitles only, e.g.
#                       "Yes, 2 English tracks: SRT, PGS (forced)".
#                       Only printed when the file has English subtitles.
#  10. Chapters         e.g. "Yes, 12 chapters". Only printed when the file
#                       has more than one chapter.
#   Lines 9 and 10 are optional, so a file has 8, 9 or 10 lines. When only
#   one of them is present it comes 9th; the "Subtitles:"/"Chapters:" label,
#   or in -p output the words "English" or "chapters", tell them apart.
#
# Only the first video track is reported. For audio, the track flagged as
# "default" is reported, or the first audio track if none is flagged.
#
# A value of "none" means the file has no track of that kind; "unknown" means
# the track exists but mediainfo could not determine the value (common for
# bitrates in MKV files that were not written by mkvmerge).
#
# Exit codes:
#   0  success
#   1  file missing/unreadable, or it has no audio or video tracks
#   2  bad command-line usage
#   3  mediainfo is not installed
#
# Requires: bash 4+, mediainfo, awk.
#
# How the script works:
#   1. Parse the command line and check the file and mediainfo exist.
#   2. Ask mediainfo for the raw fields of the video track, the audio
#      tracks, the subtitle tracks, the chapters and the file as a whole.
#   3. Helper functions turn those raw values into common names
#      (codec names, HDR type, subtitle and chapter summaries, resolution
#      names, bitrates, duration, file size).
#   4. Pick the default audio track.
#   5. Build each output value, then print them in a fixed order, adding
#      the subtitles and chapters lines only when they apply.
#
# Design choices, in short:
#   - mediainfo, not ffprobe: mediainfo is a small package that only reads
#     files, and it names things ffprobe doesn't name directly, such as
#     the HDR format ("Dolby Vision", "HDR10+") and commercial names like
#     "Dolby TrueHD with Dolby Atmos".
#   - mediainfo's --Inform templates, not its JSON or full text output: a
#     template prints only the fields we ask for, in our order, one line per
#     track. Plain bash can split that with `read`, so the script needs no
#     JSON tool such as jq, and changes to mediainfo's normal text layout
#     can't break it.
#   - Plain bash plus awk: bash only does whole-number maths, so awk (found
#     on every Unix-like system) is used where a decimal result is needed.
#   - A fixed output order with an optional plain mode (-p), so other scripts
#     can read the result line by line. Lines 1-8 are always present and
#     always in the same place; new lines are only ever added after them.
#     Lines that only sometimes apply (subtitles, chapters) are left out
#     rather than printed as "No", so they come last.

# Stop on errors (-e), on use of unset variables (-u), and when any command
# in a pipeline fails (-o pipefail), rather than printing wrong output.
set -euo pipefail

usage() {
    echo "Usage: ${0##*/} [-p] FILE" >&2
    exit 2
}

# ----------------------------------------------------------------------------
# Command-line parsing
# ----------------------------------------------------------------------------

# getopts reads the options before the file name. The leading ":" in ":ph"
# makes it report unknown options to us quietly instead of printing its own
# error, so we can show our usage message.
plain=0
while getopts ":ph" opt; do
    case $opt in
        p) plain=1 ;;
        *) usage ;;     # -h and any unknown option
    esac
done
shift $((OPTIND - 1))    # drop the options, leaving just the file name
[[ $# -eq 1 ]] || usage
file=$1

command -v mediainfo >/dev/null || { echo "error: mediainfo is not installed" >&2; exit 3; }
[[ -f $file && -r $file ]] || { echo "error: cannot read '$file'" >&2; exit 1; }

# mi TEMPLATE
# Run mediainfo with an --Inform template, which prints only the fields we
# name. A template looks like "Section;%Field1%|%Field2%\n": the section is
# General, Video, Audio, Text (subtitles) or Menu (chapters), and the
# template is repeated for every track in that section. We separate fields
# with "|" and end each track with a newline so every track becomes one line
# that `read` can split.
# "|" is used as the separator because it doesn't appear in the values we
# ask for, while spaces, commas and slashes do (e.g. "Dolby Vision / SMPTE
# ST 2086"). An empty field stays empty between two "|", so the fields
# always line up with the variable names. "--" stops a file name that
# starts with "-" from being read as a mediainfo option.
mi() {
    mediainfo --Inform="$1" -- "$file"
}

# ----------------------------------------------------------------------------
# Gather raw fields from mediainfo
# ----------------------------------------------------------------------------

# First video track only (head -n1). Format_Version tells MPEG-1 from MPEG-2;
# ScanType tells progressive from interlaced. BitRate_Nominal is the
# encoder's target bitrate, used when the measured BitRate is missing.
# CodecID (the FourCC in AVI files, e.g. DIVX or XVID), CodecID_Hint and
# Encoded_Library (e.g. "DivX503b1393p") are only used to tell DivX and Xvid
# apart within MPEG-4 Part 2.
# HDR_Format (e.g. "SMPTE ST 2086", "Dolby Vision"), HDR_Format_Compatibility
# (e.g. "HDR10", "HDR10+ Profile B") and transfer_characteristics (e.g. "PQ",
# "HLG") are used to tell whether the video is HDR, and which kind.
# `|| true` keeps `set -e` from aborting when there is no video track: `read`
# returns failure when it gets no input at all, and the variables are then
# left empty, which the code below treats as "no video".
# `< <(...)` (process substitution) is used instead of `mi ... | read`
# because each part of a pipeline runs in a subshell, so the variables set
# by `read` would be lost as soon as the pipeline ended.
IFS='|' read -r v_fmt v_ver v_width v_height v_scan v_br v_br_nom v_codecid v_hint v_lib \
               v_hdr v_hdr_compat v_transfer \
    < <(mi 'Video;%Format%|%Format_Version%|%Width%|%Height%|%ScanType%|%BitRate%|%BitRate_Nominal%|%CodecID%|%CodecID_Hint%|%Encoded_Library%|%HDR_Format%|%HDR_Format_Compatibility%|%transfer_characteristics%\n' | head -n1) || true

# Whole-file values: duration in milliseconds, the overall bitrate, and the
# file size in bytes. These come from the General section rather than the
# tracks because a file's length and size belong to the file as a whole, and
# the overall bitrate is needed to estimate a missing video bitrate below.
# Each section is a separate mediainfo call because one --Inform template
# can only describe one section.
IFS='|' read -r g_dur g_br g_size < <(mi 'General;%Duration%|%OverallBitRate%|%FileSize%\n') || true

# Every audio track, one line each, so we can choose the default one later.
# Format_Profile distinguishes MP2 from MP3; Format_Commercial_IfAny gives
# marketing names such as "Dolby TrueHD" or "DTS-HD MA". Default is Yes/No.
# mapfile reads each line into one array element. sed '/^$/d' removes blank
# lines, which mediainfo prints for a file with no audio, so an audio-free
# file gives an empty array instead of one empty "track".
mapfile -t audio < <(mi 'Audio;%Format%|%Format_Profile%|%Format_Commercial_IfAny%|%BitRate%|%BitRate_Nominal%|%Default%\n' | sed '/^$/d')

# Every subtitle track, one line each. mediainfo calls subtitles "Text"
# tracks; this covers subtitle streams stored in the file (SRT, ASS, PGS,
# VobSub, MP4 Timed Text, ...) and closed captions carried inside the video
# stream (EIA-608/708), which mediainfo also lists as Text. Separate .srt
# files next to the video are not part of the file and are not counted.
# Language is the track's language code ("en", "en-US"), used to pick out
# English tracks; Language/String is its name ("English"), kept as a
# fallback in case the code is in an unusual form. Forced is Yes for tracks
# meant to be shown even when subtitles are off (e.g. for foreign-language
# dialogue).
mapfile -t subs < <(mi 'Text;%Format%|%Language%|%Language/String%|%Forced%\n' | sed '/^$/d')

# Chapter marks. mediainfo puts chapters in a "Menu" section, with each
# chapter as one entry; Chapters_Pos_Begin and Chapters_Pos_End are the
# positions of the first entry and one past the last, so End - Begin is the
# number of chapters. Only the first Menu is read (head -n1) because MP4
# files often store the same chapters twice (a QuickTime chapter track and a
# Nero "chpl" list), which mediainfo reports as two Menus.
IFS='|' read -r ch_begin ch_end < <(mi 'Menu;%Chapters_Pos_Begin%|%Chapters_Pos_End%\n' | head -n1) || true

if [[ -z ${v_fmt:-} && ${#audio[@]} -eq 0 ]]; then
    echo "error: '$file' has no audio or video tracks mediainfo recognises" >&2
    exit 1
fi

# ----------------------------------------------------------------------------
# Helpers that turn raw mediainfo values into common names
# ----------------------------------------------------------------------------

# mpeg4_flavour and video_name below are copied into find-janky-codecs.sh so
# that both scripts name codecs the same way; keep the copies in step.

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

# audio_name FORMAT FORMAT_PROFILE COMMERCIAL_NAME
# Map mediainfo's audio format name to the name most people know it by.
audio_name() {
    case $1 in
        "MPEG Audio")   # MP2 and MP3 share a format name; the profile is the layer
                        case $2 in "Layer 3") echo "MP3" ;; "Layer 2") echo "MP2" ;; *) echo "MPEG Audio" ;; esac ;;
        AC-3)           echo "Dolby Digital (AC-3)" ;;
        E-AC-3)         echo "Dolby Digital Plus (E-AC-3)" ;;
        "MLP FA")       echo "${3:-Dolby TrueHD}" ;;   # TrueHD; the commercial name may add "with Atmos"
        DTS)            echo "${3:-DTS}" ;;            # prefer "DTS-HD Master Audio" etc. when given
        *)              echo "$1" ;;                   # AAC, Opus, FLAC, Vorbis, PCM, ...
    esac
}

# hdr_name HDR_FORMAT HDR_COMPATIBILITY TRANSFER_CHARACTERISTICS
# Say which kind of high dynamic range the video uses, or "No (SDR)".
# A file can carry more than one kind; they are listed together, e.g.
# "Dolby Vision, HDR10" for Dolby Vision with an HDR10 base layer that
# players without Dolby Vision can show.
hdr_name() {
    local fmt=$1 compat=$2 trc=$3
    local kinds=()

    # Dolby Vision: mediainfo names it in HDR_Format.
    if [[ $fmt == *"Dolby Vision"* ]]; then
        kinds+=("Dolby Vision")
    fi

    # HDR10+ (dynamic metadata, SMPTE ST 2094-40, which mediainfo calls
    # "SMPTE ST 2094 App 4"). HDR10+ always has an HDR10 base, so plain
    # HDR10 is not listed again.
    if [[ $fmt == *"2094 App 4"* || $compat == *"HDR10+"* ]]; then
        kinds+=("HDR10+")
    # HDR10: PQ with static mastering metadata (SMPTE ST 2086). The regex
    # matches "HDR10" but not "HDR10+".
    elif [[ $fmt == *"2086"* || $compat =~ HDR10($|[^+]) ]]; then
        kinds+=("HDR10")
    # PQ transfer with no HDR metadata and no Dolby Vision: still HDR, but
    # not strictly HDR10. (Dolby Vision profile 5 also uses PQ, but players
    # without Dolby Vision can't show it, so it isn't listed as PQ here.)
    elif [[ $trc == PQ || $trc == *2084* ]] && (( ${#kinds[@]} == 0 )); then
        kinds+=("HDR (PQ)")
    fi

    # HLG (Hybrid Log-Gamma, ARIB STD-B67), used mostly in broadcast and
    # phone video; Dolby Vision profile 8.4 has an HLG base.
    if [[ $trc == HLG || $trc == *B67* || $compat == *HLG* ]]; then
        kinds+=("HLG")
    fi

    if (( ${#kinds[@]} == 0 )); then
        echo "No (SDR)"
        return
    fi
    # Join the kinds with ", ".
    local out=${kinds[0]} k
    for k in "${kinds[@]:1}"; do
        out+=", $k"
    done
    echo "$out"
}

# subtitle_format FORMAT
# Map mediainfo's subtitle format name to the name people know it by.
subtitle_format() {
    case $1 in
        UTF-8)            echo "SRT" ;;           # plain text subtitles in MKV (S_TEXT/UTF8) are SubRip
        "Timed Text")     echo "MP4 Timed Text" ;;
        EIA-608|EIA-708)  echo "${1/EIA/CEA} captions" ;;   # the standards are now published as CEA-608/708
        *)                echo "${1:-unknown format}" ;;      # ASS, PGS, VobSub, DVB Subtitle, ...
    esac
}

# is_english CODE NAME
# Succeed if a track's language is English. mediainfo gives the code as
# "en", or with a region as "en-US" / "en-GB"; some files use the 3-letter
# code "eng". The ${,,} lower-casing makes "EN" match too. The name
# ("English") is checked as well, in case only that is set.
is_english() {
    local code=${1,,} name=${2,,}
    [[ $code == en || $code == en-* || $code == eng || $name == english* ]]
}

# subtitles_summary
# Describe the English subtitle tracks in $subs, e.g.
# "Yes, 2 English tracks: SRT, PGS (forced)", or print nothing if there are
# none, so the Subtitles line is left out.
# Only English tracks are counted. Tracks in other languages, and tracks with
# no language tag (whose language can't be known), are ignored.
# Each track is shown by its format, with "(forced)" for forced tracks.
# The format answers the question people usually have next: are they text
# (SRT, ASS, Timed Text, which can be restyled and searched) or images
# (PGS, VobSub).
subtitles_summary() {
    local n=0 list="" t fmt code name forced desc
    for t in ${subs[@]+"${subs[@]}"}; do
        IFS='|' read -r fmt code name forced <<< "$t"
        if ! is_english "$code" "$name"; then
            continue
        fi
        desc=$(subtitle_format "$fmt")
        if [[ $forced == Yes ]]; then
            desc+=" (forced)"
        fi
        list+="${list:+, }$desc"    # ${list:+, } adds ", " before every item but the first
        n=$(( n + 1 ))
    done
    if (( n == 0 )); then
        return    # no English subtitles: print nothing, and the line is left out
    fi
    local word=tracks
    if (( n == 1 )); then
        word=track
    fi
    echo "Yes, $n English $word: $list"
}

# chapters_summary BEGIN END
# Print e.g. "Yes, 12 chapters", or nothing when the file has fewer than two
# chapters (or mediainfo gave values that aren't numbers), so the line is
# left out. A single chapter is ignored because it just spans the whole
# video: some tools add one "Chapter 1" to every file, and it gives no way
# to jump around.
chapters_summary() {
    local b=${1:-} e=${2:-}
    [[ $b =~ ^[0-9]+$ && $e =~ ^[0-9]+$ ]] || return 0
    local n=$(( e - b ))
    if (( n <= 1 )); then
        return 0
    fi
    echo "Yes, $n chapters"
}

# resolution_name WIDTH HEIGHT SCAN_TYPE
# Give the common resolution name plus the exact size, e.g. "1080p (1920x1080)".
# Width is checked as well as height so letterboxed or cropped widescreen
# video (e.g. 1920x800 or 3840x1600) still gets the name people expect.
# Interlaced video gets an "i" instead of "p" (1080i, 576i).
# The checks go from largest to smallest and the first match wins, so each
# threshold only has to say "at least this big". The width thresholds sit a
# little below the standard widths (e.g. 1800 for 1920) so that slightly
# cropped video still gets the expected name.
# find-low-resolution.sh uses the 720p limits (1200 wide or 720 high), so
# keep the two in step.
resolution_name() {
    local w=${1:-0} h=${2:-0} label
    if   (( w >= 7000 || h >= 4320 )); then label="8K"
    elif (( w >= 3200 || h >= 2160 )); then label="4K"
    elif (( w >= 2400 || h >= 1440 )); then label="1440p"
    elif (( w >= 1800 || h >= 1080 )); then label="1080p"
    elif (( w >= 1200 || h >= 720  )); then label="720p"
    elif (( h >= 576 ));                then label="576p"    # PAL SD
    # Width alone counts only from 704 (DVD widths 704/720), so letterboxed SD
    # such as 720x304 is still "480p" while 640x360 falls through to "360p".
    elif (( w >= 704 || h >= 480 ));    then label="480p"    # NTSC SD
    elif (( h > 0 ));                   then label="${h}p"   # anything smaller: just use the height
    else echo "unknown"; return
    fi
    if [[ $3 == Interlaced || $3 == MBAFF ]]; then
        label=${label%p}i    # "4K" and "8K" have no trailing p, so they stay as they are
    fi
    echo "$label (${w}x${h})"
}

# first_number VALUE
# Print the whole-number part of the first value in a mediainfo field:
# "1509000 / 768000" -> "1509000", "125.5" -> "125". Prints nothing if the
# first value is not a number.
# mediainfo lists one value per layer of the stream (for DTS-HD, the full
# stream and its core); the first is taken so a single number is shown.
# Doing this in one helper means every number is cleaned the same way before
# bash's arithmetic sees it; bash would reject "125.5" or try to evaluate
# "1509000 / 768000" as a division.
first_number() {
    local v=${1%% /*}    # keep the text before the first " /"
    v=${v%%.*}           # drop any decimals
    [[ $v =~ ^[0-9]+$ ]] && echo "$v"
    return 0
}

# bitrate BITS_PER_SECOND
# Format a bitrate as "x.x Mb/s" (1 Mb/s and above) or "x kb/s". mediainfo
# sometimes returns decimals, and for some formats (e.g. DTS-HD MA) two values
# such as "1509000 / 1509000"; first_number keeps only the whole part of the
# first value.
# This and the formatters below print "unknown" for an empty or non-numeric
# value.
# Decimal units (1 Mb/s = 1,000,000 bits/s) are used because that is how
# bitrates are quoted everywhere, unlike file sizes (see filesize below).
# Below 1 Mb/s bash's whole-number maths is enough; above it awk gives the
# one decimal place, since 4.0 and 4.9 Mb/s are quite different.
bitrate() {
    local bps
    bps=$(first_number "$1")
    [[ $bps =~ ^[0-9]+$ ]] || { echo "unknown"; return; }
    # 999,500 b/s and up would round to "1000 kb/s", so show those as Mb/s.
    if (( bps >= 999500 )); then
        awk -v b="$bps" 'BEGIN { printf "%.1f Mb/s\n", b / 1000000 }'
    else
        echo "$(( (bps + 500) / 1000 )) kb/s"    # +500 rounds to the nearest kb/s
    fi
}

# filesize BYTES
# Format a file size in binary units (KiB, MiB, GiB, TiB), the same units
# mediainfo and `ls -lh` use. The "i" in the unit makes clear that it is
# 1024-based, so the number matches what file managers on Linux show.
filesize() {
    local bytes=${1%%.*}
    [[ $bytes =~ ^[0-9]+$ ]] || { echo "unknown"; return; }
    # Bash can only do whole-number maths, so awk does the division.
    awk -v b="$bytes" 'BEGIN {
        split("bytes KiB MiB GiB TiB", unit, " ")    # unit[1]="bytes" ... unit[5]="TiB"
        i = 1
        # Divide by 1024 and step up a unit until the number, as it will be
        # printed (rounded), is below 1024, or we run out of units. Checking
        # the rounded value avoids results like "1024 KiB" or "1024.0 MiB".
        while (i < 5 && (i <= 2 ? b + 0.5 >= 1024 : b >= 1023.95)) { b /= 1024; i++ }
        # Whole numbers for bytes and KiB; one decimal place above that.
        if (i <= 2) printf "%d %s\n", b + 0.5, unit[i]
        else        printf "%.1f %s\n", b, unit[i]
    }'
}

# duration MILLISECONDS
# Format a duration as H:MM:SS, rounded to the nearest second.
# mediainfo gives milliseconds, which are precise but hard to read; H:MM:SS
# is how players show length. Whole-number maths is enough here, so no awk.
duration() {
    local ms=${1%%.*}
    [[ $ms =~ ^[0-9]+$ ]] || { echo "unknown"; return; }
    local s=$(( (ms + 500) / 1000 ))    # +500 rounds to the nearest second
    # hours, minutes within the hour, seconds within the minute
    printf '%d:%02d:%02d\n' $(( s / 3600 )) $(( s % 3600 / 60 )) $(( s % 60 ))
}

# ----------------------------------------------------------------------------
# Choose the audio track to report
# ----------------------------------------------------------------------------

# Use the first track whose Default field (the last field) is "Yes";
# fall back to the first audio track if no track is flagged.
# The default track is the one a player starts with, so it is the audio
# people actually hear; in a film with a commentary or dubbed track, the
# first track in the file is not always the main one.
a_line=""
for t in ${audio[@]+"${audio[@]}"}; do    # see the bitrate estimate below for why not "${audio[@]}"
    # ${t##*|} removes everything up to the last "|", leaving the Default field.
    if [[ ${t##*|} == Yes ]]; then
        a_line=$t
        break
    fi
done
if [[ -z $a_line && ${#audio[@]} -gt 0 ]]; then
    a_line=${audio[0]}
fi
# Split the chosen track's line into its fields (all empty if there is no
# audio).
# The last field (Default) was only needed above, so "_" skips it.
IFS='|' read -r a_fmt a_prof a_comm a_br a_br_nom _ <<< "$a_line"

# ----------------------------------------------------------------------------
# Build the output values
# ----------------------------------------------------------------------------

if [[ -n ${v_fmt:-} ]]; then
    out_vcodec=$(video_name "$v_fmt" "$v_ver" "$v_codecid" "$v_hint" "$v_lib")
    out_res=$(resolution_name "$v_width" "$v_height" "$v_scan")
    out_hdr=$(hdr_name "$v_hdr" "$v_hdr_compat" "$v_transfer")

    # Prefer the measured bitrate, then the encoder's nominal bitrate.
    vb=${v_br:-$v_br_nom}

    # Some containers (notably MKV made by tools other than mkvmerge) store no
    # per-track bitrate at all. In that case estimate the video bitrate as the
    # file's overall bitrate minus every audio track's bitrate (the overall
    # figure also includes subtitles and container overhead, which is why the
    # result is marked "estimated"), but only when all of the audio bitrates
    # are known; otherwise the estimate would be misleading and we report
    # "unknown" instead.
    if [[ -z $vb && -n ${g_br:-} ]]; then
        est=$(first_number "$g_br")
        ok=1
        [[ -n $est ]] || ok=0
        # ${audio[@]+"${audio[@]}"} expands to nothing for an empty array;
        # plain "${audio[@]}" fails under `set -u` in bash 4.0-4.3.
        for t in ${audio[@]+"${audio[@]}"}; do
            # Only the BitRate and BitRate_Nominal fields are needed; "_" skips
            # the rest.
            IFS='|' read -r _ _ _ b bn _ <<< "$t"
            b=$(first_number "${b:-$bn}")
            if [[ -z $b ]]; then
                ok=0
                break
            fi
            est=$(( est - b ))
        done
        if (( ok )) && (( est > 0 )); then
            out_vbr="$(bitrate "$est") (estimated)"
        fi
    fi
    # If no estimate was made, format the stored bitrate (or "unknown").
    out_vbr=${out_vbr:-$(bitrate "$vb")}
else
    # No video track (an audio-only file).
    out_vcodec=none
    out_res=none
    out_vbr=none
    out_hdr=none
fi

if [[ -n $a_line ]]; then
    out_acodec=$(audio_name "$a_fmt" "$a_prof" "$a_comm")
    out_abr=$(bitrate "${a_br:-$a_br_nom}")
else
    out_acodec=none
    out_abr=none
fi

out_dur=$(duration "${g_dur:-}")
out_size=$(filesize "${g_size:-}")
out_subs=$(subtitles_summary)
out_chapters=$(chapters_summary "${ch_begin:-}" "${ch_end:-}")

# ----------------------------------------------------------------------------
# Print
# ----------------------------------------------------------------------------

# labels and values are parallel arrays: labels[i] names values[i]. To add an
# output line, add an entry to both. New lines go at the end so scripts that
# read `-p` output by line number keep working.
labels=("Video codec" "Audio codec" "Resolution" "Video bitrate" "Audio bitrate" "Duration" "File size" "HDR")
values=("$out_vcodec" "$out_acodec" "$out_res" "$out_vbr" "$out_abr" "$out_dur" "$out_size" "$out_hdr")
# The Subtitles line is added only when the file has English subtitles, and
# the Chapters line below only when it has more than one chapter. Both come
# after the fixed lines, so leaving them out doesn't move lines 1-8. When
# only one is present it is the 9th line; a script reading `-p` output can
# tell which by the words "English" or "chapters" in the value.
if [[ -n $out_subs ]]; then
    labels+=("Subtitles")
    values+=("$out_subs")
fi
# Likewise the Chapters line, only when the file has more than one chapter.
if [[ -n $out_chapters ]]; then
    labels+=("Chapters")
    values+=("$out_chapters")
fi
for i in "${!values[@]}"; do
    if (( plain )); then
        echo "${values[i]}"
    else
        printf '%-14s %s\n' "${labels[i]}:" "${values[i]}"    # pad labels so values line up
    fi
done
