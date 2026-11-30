# Final project recording runbook

Files live in `Submissions/Final/`.

- Length: 20 minutes maximum. Continuous, unedited screen capture of MySQL 8.
- Both members speak on camera. Screenshots do not replace the live demo.
- Public video link must open without sign-in.

## Speaking split

| Questions | Presenter | Who benefits |
| --- | --- | --- |
| Q1–Q2 | Mehakpreet Kaur | Compliance lead; privacy counsel |
| Q3–Q5 | Matthew Ragsdale | Health-sector reviewer; domain owners; annotation QA |

## Order

1. Title — name Princeton–Leuven and GKC-CI; state the demo split (Mehakpreet).
2. Problem → motivation/datasets → use case → business questions list (Mehakpreet).
3. Sources, quality, constellation model (slide 8), measures, hierarchies, SCD.
4. Load verification and performance EXPLAIN (Matthew).
5. One slide per question (SQL + result + answer), live from `Final/olap_queries.sql`:
   - Slide 14 Q1 roll-up (Mehakpreet)
   - Slide 15 Q2 quarter drill (Mehakpreet)
   - Slide 16 Q3 health slice (Matthew)
   - Slide 17 Q4 2018 dice (Matthew)
   - Slide 18 Q5 pivot (Matthew)
6. Lessons and references (Matthew).

## Demo command

```bash
docker exec -it team6-mysql mysql -uroot -pteam6 team6
```

Paste each query block from `Submissions/Final/olap_queries.sql`.
