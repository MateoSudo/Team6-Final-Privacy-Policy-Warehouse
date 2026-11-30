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

1. Title — name Princeton–Leuven and GKC-CI; state the demo split (Mehakpreet).
2. Problem statement (Mehakpreet).
3. Why it matters / why we are doing this / datasets (Mehakpreet).
4. Business use case (Mehakpreet).
5. Business questions slide — name who benefits (no speakers on this slide).
6. Sources, quality, constellation model (slide 8), measures, hierarchies, SCD.
7. Load verification and performance EXPLAIN (Matthew).
8. Live demo from `Final/olap_queries.sql`:
   - Mehakpreet: Q1 year roll-up, Q1b half, Q2 quarter — state beneficiary → Ci → SQL → decision.
   - Matthew: Q3 health, Q4 dice, optional Q5 pivot — same pattern.
9. Business questions and answers (slide 14) — recap results.
10. Lessons (Matthew).
11. OLAP operations I–II (slides 16–17) — SQL + result grids for Q1–Q5.
12. References (Matthew).

## Demo command

```bash
docker exec -it team6-mysql mysql -uroot -pteam6 team6
```

Paste each query block from `Submissions/Final/olap_queries.sql`.
