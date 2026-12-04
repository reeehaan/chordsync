# Vocal tracks and the vocal volume control

The practice screen has a mic button above the speed button. Tapping it grows a
vertical bar; dragging it turns the song's singing up or down while the song
plays. It needs the song as two separate tracks, the singing and everything
else, and the worker already made them to find the lyrics. Deployed to AWS on
2026-12-04: the worker and API images contain the code of commit `0342129`, and
the missing API Gateway routes were added in `6848a12`. Later app-only commits
(`569c513`, `db162ad`, `7b01e7b`) need no cloud change.

## What changed in the cloud

The worker splits each song once with Demucs. Before, it split a mono copy and
deleted the result when the job ended. Now it splits the stereo original,
keeps both tracks, and also gives the lyric steps what they used to get.

```text
original upload
   |
   +-- stereo decode (stereo-preprocess) --> Demucs htdemucs --two-stems vocals
   |                                         --clip-mode clamp
   |                                              |
   |                      stereo vocals + stereo instrumental
   |                          |                          |
   |                  192 kbps stereo MP3        mono 44.1 kHz 16-bit WAV
   |                  (vocal control)            at the usual workspace path
   |                          |                          |
   |              S3 playback/vocals.mp3         WhisperX, the aligners
   |              S3 playback/instrumental.mp3   and the chord extensions
   |
   +-- mono copy (normalized.wav) --> BTC chords, beats   (unchanged)
```

- Chords and beats still read the mono copy of the full song. They never touch
  the split.
- The lyric stages read `JobWorkspace.vocals` and `.instrumental` at the same
  path and in the same format as before. Only where the audio comes from changed.
- `--clip-mode clamp` clips the odd peak instead of turning the whole track
  down. Demucs' default (`rescale`) made the tracks about 1.5 dB quieter and the
  sum sounded thinner than the original. With `clamp` the sum is within 0.3 dB
  of the original.
- The switch is `CHORDSYNC_STEREO_SEPARATION_ENABLED`. It is on when the worker
  builds its configuration (`AnalysisPipelineConfig.local()`) unless set to
  `false`, and off in the dataclass default so direct construction keeps the old
  mono split. With it off the worker behaves exactly as before and makes no tracks.

Code: `backend/api/app/services/real_analysis_processor.py`
(`_run_stereo_separation`, `stereo_separation_command`, `PlaybackStems`),
`analysis/pipeline_cli.py` (`stereo-preprocess`),
`analysis/preprocessing/audio_preprocessor.py` (`channels`),
`analysis/preprocessing/playback_encoder.py` (`encode_stem`).

### Publishing

After the analysis, `AnalysisWorkerConsumer` encodes both tracks and
`AnalysisResultPublisher` stores them before the timeline, which marks the job
finished (`docs/cloud/s6-t02-storage-state.md`). It is best effort and
both-or-neither: if a track cannot be encoded or stored, neither is recorded and
the job still completes without the control. The job record has two new optional
fields, `vocals_object_key` and `instrumental_object_key`. DynamoDB needed no
schema change.

```text
jobs/{job_id}/playback/vocals.mp3
jobs/{job_id}/playback/instrumental.mp3
```

Each is about 6 MB for a 4-minute song, encrypted like the other objects, with
a `sha256` metadata entry. They sit under `playback/`, so no IAM change was
needed: the worker could already write there and the API could already sign
reads there.

## API

- `GET /analysis/library/{job_id}/vocal-tracks` and
  `GET /analysis/mine/{job_id}/vocal-tracks` return `{vocals, instrumental}`,
  each `{url, expires_in_seconds, file_type}`. The links last 600 seconds, like
  the audio link.
- The song lists (`/analysis/library`, `/analysis/mine`) have a new
  `has_vocal_tracks` flag.
- Errors: `song_not_found` (404, also for another person's private song),
  `vocal_tracks_not_found` (404, an older song), `401` without a token.
- A track is only signed when its key is inside the job's own folder
  (`jobs/{job_id}/`).
- API Gateway only passes explicit routes (`local.api_routes` in
  `infrastructure/aws/api.tf`, pinned by `tests/test_api_terraform.py`). The two
  routes were first missing from that list and answered the gateway's own
  "Not Found"; they were added in `6848a12`. Any new API route must be added
  there.

## The phone (iOS only)

Playing two files that stay in step needs a shared clock. Two just_audio players
were tried first and drifted apart by up to 102 ms (an audible echo after
pause and play), so they were rejected. The player is a small native plugin,
`mobile/packages/vocal_mix`, that runs both tracks on one `AVAudioEngine`,
started at the same `AVAudioTime`, with speed changed through
`AVAudioUnitTimePitch`.

- `VocalMixPracticeAudioPlayer` wraps the ordinary player. A song starts on its
  own file exactly as before; the first time the vocals are lowered it moves to
  the two tracks at the same position and stays there. A song saved with the
  vocals lowered starts on the tracks. The practice synchroniser (chords,
  lyrics, loop, seek) is unchanged because it only sees the player interface.
- `VocalLevelControl` is the mic button and bar. It shows only when the song's
  tracks are on the phone or the cloud has them. Android never shows it.
- Saved songs carry `vocals_path`, `instrumental_path` and `vocal_level` in
  `sessions.json`. They are optional, so older entries load unchanged. A missing
  track file means "no tracks", never a dropped song.

Where the two tracks come from:

| Situation | What happens |
| --- | --- |
| A song is analysed on this phone | When the analysis finishes the app downloads both tracks (about 12 MB) before showing the song, waiting at most 90 seconds. The original file stays. If it fails, the song still opens. |
| A library song with tracks is saved (iOS) | Only the two tracks are downloaded, not the song file. They are the song. The instrumental is the saved `audioFile`. If the links cannot be fetched, the single file is downloaded as before. |
| A library song without tracks (older songs) | The single file, as before. No mic. |
| A song opened that the lists do not know about | Practice asks the cloud once; if it has tracks the mic appears and the first tap downloads them with a progress ring. |

Both tracks are downloaded together or not at all, so a song never has one
without the other.

## What was measured (2026-12-04)

The real `RealAnalysisProcessor`, Demucs on the CPU as in the cloud, with the
switch off and on:

- **Chords:** BTC `chords.json` byte-identical on Wonderwall (189 bars) and
  Lemon (90 bars). With chord extensions on, as in the live worker, the final
  chords differed on 1 beat out of 1,108 (Lemon `D#` became `D#7`), which the
  app's default one-beat clean-up hides.
- **Lyrics:** WhisperX word error rate against LRCLIB went 0.078 to 0.067
  (Wonderwall) and 0.248 to 0.241 (Wish You Were Here). Hey Jude and Lemon
  (synced from LRCLIB) kept identical words; Lemon's line timing against
  LRCLIB's went from a mean 0.30 s to 0.22 s, with lines more than 0.5 s off
  dropping from 9 to 3.
- **Time:** unchanged. One split either way; Wonderwall 160.5 s to 159.2 s,
  Lemon 144.2 s to 133.8 s. The extra steps (stereo decode, two mix-downs)
  take under one second.

## Deployment record

| | New | Rollback |
| --- | --- | --- |
| Worker image | `worker-0342129`, `sha256:7ef20cf5a7069f1400b70e162490b588bf4c2b037b8229f1a2e1d87c04ceb8ef`, task definition 25 | `sha256:74b121575d764990bfe0dcf57fc10dd8845b7c6fa9361b80bbede851a899e485`, task definition 24 |
| API image | `api-0342129`, `sha256:ee01329afd639e00bc9a3f7612758251dfc3cd2dec7567b184a80dddd36472ed` | `sha256:4701ca6e72590b2d27fafd976aa2432117de7ee42df6c5a12aaf075870ed0c62` |

Both were built as a thin layer on the live image (only the changed Python
files copied in), checked file by file against the commit, and smoke-tested.
The plan showed only the two image changes, and the later route change was 2
resources added. Afterwards a plan showed 0 changes.

## Rolling back

- Fastest and lightest: set `CHORDSYNC_STEREO_SEPARATION_ENABLED=false` on the
  worker. New songs get today's mono split and no tracks; the API and app keep
  working.
- Full: apply Terraform with the rollback digests above
  (`worker_image_digest` and `api_image_digest`). Pass the live inputs as well
  (`hosted_api_enabled`, `dispatcher_enabled`, `demo_token_parameter_name`,
  `model_release_id`, `chord_extensions_enabled`, the Cognito variables and the
  rest): a plan with only the saved variable file wants to destroy the hosted
  API. A correct plan on unchanged infrastructure shows 0 changes. The general
  rollback steps are in `docs/cloud/s7-t08-deployment-smoke.md`.

## Removing tracks

There is no script for this. A song's tracks are two S3 objects and two record
fields. To remove them for one song, delete
`jobs/{job_id}/playback/vocals.mp3` and `instrumental.mp3`, and clear
`vocals_object_key` and `instrumental_object_key` on its record with a
version-conditional update. The song then behaves like an older song. The
bucket has no versioning, so deleted tracks cannot be restored.
`scripts/remove_duplicate_songs.py` deletes whole songs and covers the tracks,
because it removes everything under `jobs/{job_id}/`.

## Older songs

They have no tracks and show no mic. A backfill was built
(`scripts/backfill_vocal_tracks.py`: dry run by default, `--job` for one song,
`--device mps` on a Mac) but was **not run**: it was decided that only newly
analysed songs get the control. A dry run on 2026-12-04 listed 84 songs and
645 MB to download. None still had an uploaded original, so every one would be
split from its playback copy (160 kbps MP3 at most), which is what plays today.
It writes only the two track fields and the record version.

## Limits

- iOS only. Android keeps playing the single file and shows no control.
- The control needs the tracks on the phone. A song saved from the library
  as its two tracks is about 12 MB instead of about 5 MB.
- Tracks come from the stereo original, but the playback copy that already
  existed is unchanged.
- The tracks are output of the Demucs model and are now handed to app users.
  That needs the owner's confirmation: see `docs/licensing/demucs-htdemucs.md`.
- Untested on a real iPhone at the time of writing; verified in the simulator
  and by unit tests (1,555 backend and 642 app tests when this was written).
