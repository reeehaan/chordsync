# Demucs htdemucs weights licensing decision

- Asset: Demucs `htdemucs` pretrained weights, `955717e8-8726e21a.th`
- Upstream: <https://github.com/facebookresearch/demucs> (demucs 4.0.1),
  downloaded from
  `https://dl.fbaipublicfiles.com/demucs/hybrid_transformer/955717e8-8726e21a.th`
- SHA-256: `8726e21a993978c7ba086d3872e7608d7d5bfca646ca4aca459ffda844faa8b4`
  (84,141,911 bytes). Byte-identical to the upstream download (S3 multipart
  ETag `717b8271e7f909c2395df6c94a03b50a-6` recomputed locally).
- Decision date: 2026-10-12
- Decided by: ChordSync project owner
- Status: **APPROVED — NON-COMMERCIAL RESEARCH USE ONLY — PRIVATE AWS ACCOUNT**

## Decision

Approved for non-commercial research use only, within ChordSync's private AWS
account, on the same terms as the BTC checkpoint
(`docs/licensing/btc-checkpoint.md`). The weights are not redistributed, not
bundled in the app or any image, and not publicly accessible. Revisit before
any public or commercial release.

## Basis

- The Demucs README states "Demucs is released under the MIT license as found
  in the LICENSE file" (Copyright (c) Meta Platforms, Inc. and affiliates). It
  does not name the pretrained weights separately.
- The README states `htdemucs` was "trained on MusDB + 800 songs". MUSDB18-HQ
  is distributed for non-commercial research, and the terms of the additional
  800 songs are not published.
- This is the owner's acceptance of that uncertainty for a narrow, private,
  non-commercial research scope. It is not a finding that the weights are MIT
  licensed or freely redistributable, and it is not legal advice.

## Conditions and re-review

The conditions and re-review triggers are the same as for the BTC checkpoint:
private S3 and worker ephemeral storage only, read only by the worker task
role, manifest `"license_status": "approved"`, and re-review before any public
release, commercial use, distribution outside the private AWS account, or if
upstream publishes terms for the weights.

## Change recorded 2026-12-04: separated tracks are given to app users

**Status of this change: for the project owner to confirm.** The approval above
was given on 2026-10-12 for the weights and for the worker's own use of the
separated audio. This section records a new use so that it is a decision made
on purpose and not a side effect. It is not a finding that the new use is
allowed.

### What changed

The worker used to keep the separated vocals and instrumental files only inside
its temporary workspace and delete them when the job ended. Since the vocal
volume feature (`docs/cloud/vocal-tracks.md`) it also encodes both as MP3 files,
stores them in the private artifact bucket next to the song's playback audio,
and the API gives short-lived download links for them to signed-in app users
(shared library songs to any app token, private songs only to their owner). The
phone keeps them so the person can turn the singing up and down.

### What did not change

- The weights are still not redistributed: not in the app, not in any image, not
  publicly accessible, and read only by the worker task role.
- The tracks are made from songs that people uploaded to the private demo, and
  they are given only to people who can already download those same songs.
- Scope is still private, non-commercial, and the private AWS account.

### Why it needs a decision

The tracks are output of the model, sent outside the AWS account to people's
phones. Condition 1 above ("private S3 and worker ephemeral storage only") and
the re-review trigger "distribution outside the private AWS account" were
written about the weights. Whether the model's output counts is not settled by
anything in the upstream notes, which state no terms for outputs, and the
training data (MUSDB18-HQ plus 800 songs) is the source of the original
uncertainty. The separated audio also contains the original recordings of the
people who uploaded them.

### Options for the owner

1. Accept it for the same narrow scope (private demo, non-commercial) and keep
   this section as the record. Re-review before any public or commercial
   release, as already required.
2. Not accept it: switch the feature off by setting
   `CHORDSYNC_STEREO_SEPARATION_ENABLED=false` on the worker (no new songs get
   tracks) and stop handing out links. Songs already analysed keep their tracks
   in storage until deleted; see "Removing tracks" in `docs/cloud/vocal-tracks.md`.

Re-review triggers are unchanged and now also include: any public or commercial
release, or giving the tracks to anyone who could not already download the song.
