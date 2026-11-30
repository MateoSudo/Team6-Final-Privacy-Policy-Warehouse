# Team 6 Final — Privacy-policy snapshot warehouse

CSCI 7435 Data Warehousing (Fall 2026)  
Matthew Ragsdale and Mehakpreet Kaur

Standalone submission repo: MySQL 8 ETL, Folio SQL, deck, summary, and evidence map. No 48 GB source dump.

## Layout

| Path | Contents |
| --- | --- |
| `folio/schema_load.sql` | Folio build+load script |
| `folio/olap_queries.sql` | Five business questions with C1–Ck labels |
| `folio/Team6_Final_Slides.pdf` | 14-slide deck |
| `folio/Team6_Final_Summary.pdf` | 1-page summary |
| `folio/Team6_Final_EvidenceMap.pdf` | Literature evidence map |
| `mysql/` | Modular schema, load, checks, `run.sh` |
| `data/working_*.csv` | Frozen 100-site extract |
| `docs/` | Demo notes and recording runbook |

## Who benefits / who presents

| Q | Who benefits | Presenter |
| --- | --- | --- |
| 1 | Compliance lead (review cadence) | Mehakpreet |
| 2 | Privacy counsel (GDPR follow-up timing) | Mehakpreet |
| 3 | Health-sector reviewer (watch list) | Matthew |
| 4 | Domain owners (2018 business vs IT) | Matthew |
| 5 | Annotation QA lead (noise floor) | Matthew |

## Load (Docker)

```bash
cd mysql
bash run.sh
```

Or on a native MySQL 8 server with `local_infile`, from `data/`:

```bash
mysql -uroot -p -e "CREATE DATABASE IF NOT EXISTS team6"
mysql -uroot -p --local-infile=1 team6 < ../folio/schema_load.sql
mysql -uroot -p team6 < ../folio/olap_queries.sql
```

## Demo

```bash
docker exec -it team6-mysql mysql -uroot -pteam6 team6
```

Paste blocks from `folio/olap_queries.sql`. Recording steps: `docs/Team6_Final_RecordingNotes.md`.
