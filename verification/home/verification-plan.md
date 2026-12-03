# Verification plan: the duration page

What a reviewer sees on the page the app serves (`pnpm run preview`). Replayed by the evidence
workflow, one screenshot per waypoint.

```yaml
url: http://127.0.0.1:4173
journey:
  - capture: home
    steps:
      - open: /
      - expect: { text: "Durations" }
```
