# Team 6 Milestone 2 warehouse

MySQL 8. The scripts rebuild the warehouse from four CSV files on an empty database. Nothing in the load is typed by hand, and a second run returns the same rows and the same query results. No step samples at random. The one random draw in the extract, the hand-check sample in `normalize_text.py`, uses seed 7435 and does not feed the load.

## Source files

| File | Rows | What it holds |
| --- | --- | --- |
| `working_sites.csv` | 100 | One row per site in the cut, with the semicolon-packed category string |
| `working_snapshots.csv` | 2,196 | One row per privacy-policy snapshot, with the raw-text SHA-1 |
| `working_annotations.csv` | 1,760 | One row per GKC-CI parameter on an annotated snapshot |
| `working_text_hash.csv` | 2,196 | One SHA-1 of the normalized policy text per snapshot |

The four CSV files are the frozen 100-site extract and are the source files for this package. They sit in this directory when this folder is the unzipped package. In the course repository they sit in `Data/profile/`, and `run.sh` uses that directory when the CSV files are not beside the script.

`profile_sources.py` and `normalize_text.py` are included to show how the extract was made. They read the 48.2 GB Princeton–Leuven SQLite release and the GKC-CI archive, which are too large to redistribute. `fetch_sources.py` downloads both. You do not need to run them to rebuild the warehouse.

## Run order with Docker

From this directory:

```bash
bash run.sh
```

`run.sh` does the following, in this order.

1. Start MySQL 8 in Docker, database `team6`, and mount the CSV directory at `/import`. The client runs from `/import`.
2. `schema.sql` creates the staging tables, every dimension, the bridge, both fact tables, and `etl_reject`.
3. `load.sql` loads the CSV files, writes rejects, loads dimensions, looks up surrogate keys, and loads facts.
4. `checks.sql` prints the reconciliation for every warehouse table, then stops the load if any table does not balance or if a grain, orphan, or bridge check fails.
5. `queries.sql` runs the five OLAP queries.
6. Repeat steps 2 through 5 and stop if the query output differs.

The container stays up for the live query.

```text
host 127.0.0.1
port 3306
database team6
user root
password team6
```

```bash
docker exec -it team6-mysql mysql -uroot -pteam6 team6
```

Then run the roll-up at the top of `queries.sql`. That is the live query.

On Windows, from the repository root, follow `Code/DEMO.md`. The short form is:

```powershell
powershell -File Code/setup_demo.ps1
powershell -File Code/demo_sample.ps1
```

The setup script leaves a `team6-mysql` loaded by this build alone and reloads one with the Unknown member at key 0. The menu prints a seeded sample, shows the keys, calendar, cuboids, and SCD types of each dimension, and runs each business question in `queries.sql`. The local-model choice uses a GPU when one has 8 GiB free. `-Mode cpu` forces Qwen2.5-1.5B-Instruct on CPU, on port 8001. `-Mode gpu` forces the GPU model.

```bash
bash run.sh --down
```

removes the container.

## Run order without Docker

On a running MySQL 8 server with `local_infile` enabled (`SET GLOBAL local_infile = 1;`), run the client from the directory that holds the four CSV files. `LOAD DATA LOCAL INFILE` reads them by their bare names from there.

```bash
mysql -uroot -p -e "CREATE DATABASE IF NOT EXISTS team6"
mysql -uroot -p --local-infile=1 team6 < schema.sql
mysql -uroot -p --local-infile=1 team6 < load.sql
mysql -uroot -p --local-infile=1 team6 < checks.sql
mysql -uroot -p team6 < queries.sql
```

## Other files

`proof.sql` holds both grain checks, one orphan check per foreign key, the bridge-weight checks, and the healthscout.com Type 2 rows. `checks.sql` already requires those checks to pass. Run `proof.sql` when you need the result grid for the design log.
