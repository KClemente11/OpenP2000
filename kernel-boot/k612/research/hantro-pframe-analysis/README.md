Offline analysis scripts for hantro-mainline-pframe-errors.md (Python 3, no
packages; ffmpeg for the reference decodes). Paths to the captures are
hard-coded to this worktree's kernel-boot/build/k612/logs and k419/h264.

- nal.py, h264bits.py: Annex-B NAL splitting, SPS/PPS/P-slice header parsing.
- gopstarts.py: where in each GOP the wrong pictures start (all CRC runs).
- trailers.py: identifies the capture buffer of each picture from its
  never-written motion-vector trailer.
- map.py N: macroblock map of picture N of hantro-first45.raw against the
  software decode.
- graft.py IN OUT G S: stream of pictures 0..G followed by picture S's slice,
  renumbered, so S is predicted from picture G (then decode with ffmpeg).
- mbcls.py N CAND...: per-macroblock comparison of picture N with candidate
  decodes.
- reorder.py, skipframe.py: other reference-substitution emulations (both
  negative, kept for the record).
