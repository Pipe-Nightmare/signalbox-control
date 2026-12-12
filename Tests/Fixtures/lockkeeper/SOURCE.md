# Lockkeeper observation v2

The [JSON Schema](queue-observation-v2.schema.json) and three valid fixtures
([idle](idle.json), [gating](gating.json), and [after red](after-red.json)) are
unchanged copies from Lockkeeper S-12, commit
`5b7c2614bb700f7ccdb440c12be8e130b8ad5bd4`. The schema comes from
`schemas/queue-observation-v2.schema.json` and the fixtures from
`schemas/fixtures/queue-observation-v2/valid/`. The fixtures use example paths,
names, and process IDs.

Lockkeeper writes `queue-observation-v2.json` with schema ID
`lockkeeper-observation/v2`. Timestamps are numeric Unix seconds. The producer
also enforces S-13's cross-field rules, including a 1 MiB limit, a positive
publication lifetime of at most 120 seconds, and agreement between
`membership.refs` and the member entries in `items`. The schema describes the
producer's format. Control ignores unknown fields as specified in
[the S-75 brief](../../../SLICES.md#s-75--a-lockkeeper-runners-file-replays-as-its-merge-queue).

All three upstream fixtures use `source.key: "example"`. For a replay with
two runners, make a temporary copy of one fixture and change its `source.key`
to a distinct example key. Keep the upstream files unchanged.
