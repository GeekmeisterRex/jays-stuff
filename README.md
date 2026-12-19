# Jays Stuff

Small standalone tools, one folder each. Each folder has its own README.

| Folder | What it does |
| --- | --- |
| [`video-info/`](video-info/) | `codecs.sh` prints a video file's codecs, resolution, bitrates, length, size and HDR type, plus English subtitles and chapters when present, using mediainfo. `scan-videos.sh` runs it on every video in the current folder. `find-hevc.sh` lists the full paths of the H.265 (HEVC) videos, `find-low-resolution.sh` those below 720p, and `find-janky-codecs.sh` those that are neither H.264 nor H.265, with their codec. |
