#!/usr/bin/env bash
set -euo pipefail

# Read-only explanation of the storage report. It runs no cluster command.
cat <<'EXPLANATION'
Objective
  Say how much each environment has stored and how fast it is growing, and how full the
  shared export is. The export is one filesystem: every environment's bytes come out of
  the same capacity, so a report that showed only per-environment totals would miss the
  risk that matters.

Where the growth numbers come from
  The objects' own LastModified timestamps. That is why the report needs no history and no
  previous run to compare against: a bucket whose objects were all written in the last hour
  is growing, one whose newest object is a week old is not.

How the windows are computed
  An ISO-8601 timestamp is ordered text, so comparing prefixes is a valid interval test.
  The report builds "one hour ago", "one day ago" and "seven days ago" as strings and asks
  how many bytes carry a timestamp at or after each. This keeps the work inside one pass
  of awk, whose build in the container has no date arithmetic at all.

What you see, and what to do with it
  - `used` per environment: a bucket that only grows and never expires is the failure this
    report exists to catch before the export fills.
  - `last-1h`, `last-24h`, `last-7d`: the fill rate. A loud environment shows up here first.
  - `per-hour-24h`: the day's growth divided by 24, which is the number to compare against
    a retention window.
  - `shared export`: used, free and percent full. At 100% every environment fails at once,
    including the ones that were behaving.

Signals
  Signal of success: one row per environment, a total, and a shared export line with a
  percentage.
  Signal of failure: "no supervisor key in rustfs; run the keys action first", or
  "shared export: capacity unavailable" when the NFS server is unreachable.

Why this is read-only
  It lists buckets with the supervisor credential, which can read and list and cannot
  write. The report cannot change what it measures.
EXPLANATION
