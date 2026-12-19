# video-info

Five small scripts for looking at video files. All of them use
[mediainfo](https://mediaarea.net/en/MediaInfo) to read the files.

- `codecs.sh` prints a short summary of one video file (described first
  below).
- `scan-videos.sh` runs `codecs.sh` on every video in the current folder.
- `find-hevc.sh` lists the full paths of the H.265 (HEVC) videos in the
  current folder.
- `find-low-resolution.sh` lists the full paths of the videos in the
  current folder whose resolution is lower than 720p.
- `find-janky-codecs.sh` lists the videos in the current folder that are
  not H.264 or H.265, with the codec each one uses.

## Install

```sh
sudo apt install mediainfo        # Debian/Ubuntu
sudo dnf install mediainfo        # Fedora
chmod +x codecs.sh scan-videos.sh find-hevc.sh find-low-resolution.sh find-janky-codecs.sh
```

`codecs.sh` needs bash 4 or newer. `scan-videos.sh` and the three
`find-*.sh` scripts need bash 4.4 or newer. Current Linux distributions have
these. macOS ships bash 3.2, so install a newer bash there with Homebrew
(`brew install bash`).

## Usage

```sh
./codecs.sh movie.mkv        # labelled output
./codecs.sh -p movie.mkv     # values only, one per line
```

Example:

```
Video codec:   H.264
Audio codec:   AAC
Resolution:    1080p (1920x1080)
Video bitrate: 4.0 Mb/s
Audio bitrate: 130 kb/s
Duration:      0:00:05
File size:     2.5 MiB
HDR:           No (SDR)
Subtitles:     Yes, 2 English tracks: SRT, PGS (forced)
Chapters:      Yes, 12 chapters
```

The lines always appear in this order: video codec, audio codec, resolution,
video bitrate, audio bitrate, duration, file size, and HDR, followed by
English subtitles and chapters when the file has them.

## Output

| Line | Shows | Example |
| ---- | ----- | ------- |
| 1 | Video codec | `H.264`, `H.265 (HEVC)`, `MPEG-4 Part 2 (DivX)` |
| 2 | Audio codec (default track) | `AAC`, `Dolby Digital (AC-3)`, `MP3` |
| 3 | Resolution | `4K (3840x2160)`, `1080p (1920x1080)`, `576i (720x576)` |
| 4 | Video bitrate | `4.0 Mb/s` |
| 5 | Audio bitrate (default track) | `192 kb/s` |
| 6 | Duration (H:MM:SS) | `1:42:07` |
| 7 | File size | `1.4 GiB` |
| 8 | HDR | `HDR10`, `HDR10+`, `Dolby Vision, HDR10`, `HLG`, `No (SDR)` |
| 9 | English subtitles (only when present) | `Yes, 1 English track: SRT`, `Yes, 2 English tracks: SRT, PGS (forced)` |
| 10 | Chapters (only when there are 2 or more) | `Yes, 12 chapters` |

## How it works

The script runs `mediainfo --Inform` with a template that asks only for the
fields it needs, one line per track with fields separated by `|`. It then
converts those raw values into common names using small helper functions:

- `video_name` and `audio_name` map mediainfo format names to common names.
- `mpeg4_flavour` finds a DivX or Xvid hint for MPEG-4 Part 2 video.
- `hdr_name` works out which kind of HDR the video uses, if any.
- `chapters_summary` counts the chapter marks.
- `subtitles_summary`, `is_english` and `subtitle_format` describe the
  English subtitle tracks.
- `resolution_name` turns a width and height into 4K, 1080p, 720p, and so on.
- `bitrate`, `duration` and `filesize` format numbers for people to read.

To add an output line, add a label and a value to the two arrays at the end
of the script. Add new lines at the end so scripts that read `-p` output by
line number keep working.

## Notes

- Codec names are converted to the names people usually use. For example,
  `AVC` becomes `H.264`, `HEVC` becomes `H.265 (HEVC)`, and MPEG Audio Layer 3
  becomes `MP3`.
- MPEG-4 Part 2 video includes a DivX or Xvid hint when the file shows one,
  for example `MPEG-4 Part 2 (DivX)`. The hint comes from the encoder library
  recorded in the stream, or from the AVI FourCC (`DIVX`, `DX50`, `DIV3`, and
  so on, or `XVID`).
- Microsoft's early MPEG-4 codecs (FourCC `MP41`, `MP42`, `MP43`) are shown
  as `MS MPEG-4 v1`, `v2` or `v3`, because they are not real MPEG-4 Part 2
  and many players that handle MPEG-4 can't play them. Motion JPEG video is
  shown as `Motion JPEG`.
- The file size is shown in binary units (KiB, MiB, GiB), like `ls -lh`.
- The resolution is named from both the width and the height, so cropped
  widescreen video (such as 1920x800) is still reported as 1080p. Interlaced
  video is shown as `1080i` or `576i`.
- The HDR line lists every kind of HDR the video carries. `HDR10` means PQ
  video with HDR10 mastering metadata, and `HDR10+` and `Dolby Vision` come
  from their dynamic metadata. Dolby Vision with a fallback layer is shown as,
  for example, `Dolby Vision, HDR10`. `HDR (PQ)` means PQ video with no HDR10
  metadata, and `No (SDR)` means standard dynamic range.
- The subtitles line reports English subtitles only. It appears only when
  the file has at least one English subtitle track. Like the chapters line,
  it comes after the eight fixed lines, so those always keep their positions.
- The chapters line appears only when the file has more than one chapter. A
  single chapter just covers the whole video, so it is ignored. The line
  shows how many chapters there are. MP4 files often store their chapters
  twice, and they are counted once.
- Lines 9 and 10 are both optional, so a file gives 8, 9 or 10 lines. If
  only one of them is present, it is the 9th line. The label (`Subtitles:` or
  `Chapters:`) tells them apart. In `-p` output, the word `English` or
  `chapters` in the value does.
- A track counts as English when its language tag is `en`, `en-US`,
  `en-GB` (or another `en-` region), `eng`, or names English. Tracks in
  other languages are ignored, and so are tracks with no language tag,
  because their language can't be known. Each English track is listed by
  format, with `(forced)` for forced tracks. Closed captions carried in the
  video stream (CEA-608/708) count when they are tagged English. Separate
  `.srt` files next to the video are not counted.
- The audio lines describe the audio track marked as default. If no track is
  marked, they describe the first audio track.
- `none` means the file has no track of that kind. `unknown` means mediainfo
  could not find the value. This happens with bitrates in MKV files that
  were not made with mkvmerge.
- Exit codes: `0` means success, `1` means the file is unreadable or has no
  media tracks, `2` means bad usage, and `3` means mediainfo is missing.

## Scanning a folder: scan-videos.sh

`scan-videos.sh` runs `codecs.sh` on every video file in the current
directory. For each video it prints the file name in bright cyan, the folder
it is in (as a full path) in yellow on the next line, and then its summary.

```sh
cd ~/Videos
/path/to/video-info/scan-videos.sh       # videos in this folder
/path/to/video-info/scan-videos.sh -r    # include subfolders
/path/to/video-info/scan-videos.sh -p    # pass -p to codecs.sh (values only)
/path/to/video-info/scan-videos.sh -c | less -R   # keep the colours when paging
```

- A file counts as a video by its extension (`mp4`, `mkv`, `avi`, `mov`,
  `webm`, `ts`, `m2ts`, `vob` and others, in any letter case). The list is
  `VIDEO_EXTS` at the top of the script. Symbolic links to video files are
  included. With `-r`, links to folders are not followed.
- Keep `scan-videos.sh` in the same folder as `codecs.sh`. It looks for
  `codecs.sh` there.
- A name that contains a control character, such as a newline, is shown in
  bash quoting, for example `$'new\nline.mkv'`, so that it stays on one line.
- The colours are used only when the output goes to a terminal, so they
  don't add colour codes to files or pipes. Setting `NO_COLOR` turns them off.
  Add `-c` (or set `CLICOLOR_FORCE=1`) to keep the colours when piping, for
  example into `less -R`. The `find-*.sh` scripts follow the same colour
  rules.
- If `codecs.sh` fails on a file, the scan carries on with the other files
  and exits with `1` at the end. It also exits with `1` when no videos are
  found, or when `-r` meets a folder it can't read. In that case `find`
  prints a "Permission denied" message for it. It needs bash 4.4 or newer.

## Listing HEVC files: find-hevc.sh

`find-hevc.sh` lists the video files in the current directory that are
encoded with H.265 (HEVC). It prints only their full paths, one per line,
with the file name part shown in light cyan.

```sh
cd ~/Videos
/path/to/video-info/find-hevc.sh          # this folder
/path/to/video-info/find-hevc.sh -r       # include subfolders
/path/to/video-info/find-hevc.sh -c | less -R   # keep the colour when paging
/path/to/video-info/find-hevc.sh -r -0 | xargs -0 du -ch   # total size of HEVC files
```

- Video files are found by extension, the same way as `scan-videos.sh`.
  Symbolic links to videos are included.
- A file is listed when its first video track is HEVC. This is the same track
  that `codecs.sh` reports as `H.265 (HEVC)`.
- It asks mediainfo for just the video format instead of running
  `codecs.sh`, which keeps scans of large folders fast. It doesn't need
  `codecs.sh`, only mediainfo.
- The light cyan colour is used only when the output goes to a terminal.
  Piped or saved output, and `-0` output, is plain paths with no colour
  codes, so it can be passed straight to other commands. Setting `NO_COLOR`
  turns the colour off. If you see no colour, for example when piping into
  `less -R` or running it somewhere that isn't detected as a terminal, add
  `-c` to force it (`CLICOLOR_FORCE=1` does the same).
- Use `-0` to separate paths with NUL bytes when names might contain
  newlines. `-0` output is never coloured.
- Exit codes work like `grep`: `0` means HEVC files were found, `1` means
  none were found, `2` means bad usage or a folder that couldn't be read,
  and `3` means mediainfo is missing. They differ from `scan-videos.sh`
  because this script is a search, so `if find-hevc.sh >/dev/null; then`
  works as you'd expect. It needs bash 4.4 or newer.

## Listing low-resolution files: find-low-resolution.sh

`find-low-resolution.sh` lists the video files in the current directory
whose resolution is lower than 720p. It prints only their full paths, one
per line, with the file name part shown in light cyan. It works the same way
as `find-hevc.sh` and takes the same options.

```sh
cd ~/Videos
/path/to/video-info/find-low-resolution.sh          # this folder
/path/to/video-info/find-low-resolution.sh -r       # include subfolders
/path/to/video-info/find-low-resolution.sh -c | less -R   # keep the colour when paging
/path/to/video-info/find-low-resolution.sh -r -0 | xargs -0 du -ch   # total size
```

- "Lower than 720p" means the first video track is narrower than 1200
  pixels and shorter than 720 pixels. These are the same limits `codecs.sh`
  uses, so the files listed are exactly the ones `codecs.sh` would call
  `576p`, `480p`, `360p` and so on. Widescreen HD that has been cropped,
  such as 1280x534, counts as 720p and is not listed.
- Files whose size mediainfo can't read, and audio-only files, are not
  listed.
- Video files are found by extension, and symbolic links are included, as
  in the other scripts.
- The colour rules and the `-0` and `-c` options are the same as for
  `find-hevc.sh`.
- Exit codes work like `grep`, the same as `find-hevc.sh`: `0` means
  low-resolution files were found, `1` means none were found, `2` means bad
  usage or a folder that couldn't be read, and `3` means mediainfo is
  missing. It needs bash 4.4 or newer.

## Listing other codecs: find-janky-codecs.sh

`find-janky-codecs.sh` lists the video files in the current directory that
are **not** H.264 (AVC) or H.265 (HEVC). For each one it prints the full
path, a tab, and the codec it actually uses. On a terminal the file name is
shown in light cyan and the codec in yellow. It takes the same options as
the other `find-*.sh` scripts.

```sh
cd ~/Videos
/path/to/video-info/find-janky-codecs.sh          # this folder
/path/to/video-info/find-janky-codecs.sh -r       # include subfolders
/path/to/video-info/find-janky-codecs.sh -c | less -R   # keep the colour when paging
/path/to/video-info/find-janky-codecs.sh -r | cut -f2 | sort | uniq -c   # count by codec
/path/to/video-info/find-janky-codecs.sh -r -0 | xargs -0 du -ch          # total size
```

Example:

```
/home/jay/Videos/old film.avi	MPEG-4 Part 2 (DivX)
/home/jay/Videos/trailer.webm	VP9
```

- H.264 and H.265 are left out because almost every TV, phone, browser and
  hardware player can play them. Everything else is listed, including newer
  codecs such as AV1 and VP9, because many older devices can't play them.
- The codec is named the same way as in `codecs.sh`, for example `MPEG-2`,
  `MPEG-4 Part 2 (DivX)`, `VP9`, `AV1` or `ProRes`. Only the first video
  track is checked. Audio-only files and files mediainfo can't read are not
  listed.
- A tab separates the path from the codec, so `cut -f1` gives the paths and
  `cut -f2` the codecs. With `-0` only the paths are printed, NUL-separated,
  so they can go straight to `xargs -0`.
- Colours, `-c`, and exit codes work the same as in `find-hevc.sh`: `0`
  means files were found, `1` none, `2` bad usage or an unreadable folder,
  and `3` that mediainfo is missing. It needs bash 4.4 or newer.
