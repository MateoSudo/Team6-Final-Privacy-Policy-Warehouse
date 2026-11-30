# Final project recording runbook

Files live in `Submissions/Final/`.

- Length: 20 minutes maximum. Continuous, unedited screen capture of MySQL 8.
- Both members speak on camera. Screenshots do not replace the live demo.
- Public video link must open without sign-in.

## Speaking split

| Questions | Presenter | Who benefits |
| --- | --- | --- |
| Q1–Q2 | Mehakpreet Kaur | Compliance lead; privacy counsel |
| Q3–Q4 | Matthew Ragsdale | Health-sector reviewer; domain owners |
| Q5 (if time) | Matthew Ragsdale | Annotation QA lead |

## Order

1. Title and use case (Mehakpreet).
2. Business questions slide — name who benefits and who presents each question.
3. Sources, quality, model, measures, hierarchies, SCD (Mehakpreet).
4. Load verification and performance EXPLAIN (Matthew).
5. Live demo from `Final/olap_queries.sql`:
   - Mehakpreet: Q1 year roll-up, Q1b half, Q2 quarter — state beneficiary → Ci → SQL → decision.
   - Matthew: Q3 health, Q4 dice, optional Q5 pivot — same pattern.
6. Lessons and references (Matthew).

## Demo command

```bash
docker exec -it team6-mysql mysql -uroot -pteam6 team6
```

Paste each query block from `Submissions/Final/olap_queries.sql`.
