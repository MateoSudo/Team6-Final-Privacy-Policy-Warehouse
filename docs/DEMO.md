# Demo setup

These steps start the Milestone 2 warehouse and the local model, then open the menu. Run them from the repository root. Docker Desktop has to be running before the setup script.

The four frozen CSV files must already be in `Data/profile/`:

- `working_sites.csv`
- `working_snapshots.csv`
- `working_annotations.csv`
- `working_text_hash.csv`

The setup script does not download the 48 GB source file.

## 1. Prepare the machine

```powershell
powershell -File Code/setup_demo.ps1
```

What that script does:

1. Checks that Docker answers and that the four CSV files are present.
2. If `team6-mysql` is already loaded with 2,196 snapshots by this build, it leaves that container alone. A container loaded by an older build, with the Unknown member at key 0 instead of -1, is reloaded. If the container is missing, it starts MySQL 8, loads the cut, and runs the business questions twice. The two results must match.
3. Downloads the CPU model, Qwen2.5-1.5B-Instruct Q4_K_M, into the Hugging Face cache, and pulls its image if it is not already there.
4. If a GPU has at least 8 GiB free and the GPU image is missing, pulls that image. The GPU image is a large download. A machine with no free GPU skips it and the menu uses the CPU model.

`-Mode cpu` skips the GPU image. `-Mode gpu` still prepares the CPU weights, and it fails the GPU step when no GPU has 8 GiB free.

Database `team6` listens on `127.0.0.1:3306`. The user is `root` and the password is `team6`.

## 2. Open the menu

```powershell
powershell -File Code/demo_sample.ps1
```

| Choice | What it shows |
| --- | --- |
| 1 | Five snapshot rows. Seed 7435 always returns the same five. Enter moves to the next row. `-Seed` and `-N` change the draw. |
| 2 | The dimensions in four screens. First, each dimension's surrogate key, natural key (including `ease_code` and `group_code`), Unknown key (-1), row count, SCD type, and whether it is conformed. Second, the `dim_date` calendar range beside the capture dates in the fact. Third, the five-level date hierarchy (day→month→quarter→half→year) and cuboid counts (48 and 72). Fourth, the Type 2, Type 1, and Type 0 choices, the substantive-change definition, and the healthscout.com Type 2 rows. |
| 3 | The five business questions in `Code/mysql/queries.sql`. The year roll-up is marked as the live query. |
| 4 | One short reply from the local model. |
| q | Quit. |

The model choice is automatic. A GPU with at least 8 GiB free serves `Qwen/Qwen2.5-7B-Instruct-AWQ` on port 8000. Otherwise Qwen2.5-1.5B-Instruct runs on CPU on port 8001. The menu prints which one it chose and why. `-Mode cpu` and `-Mode gpu` force that choice. A server that is already answering is reused. The CPU server does not replace the GPU server.

## 3. Stop the warehouse

```powershell
docker rm -f team6-mysql
```

That removes the loaded database. Run the setup script again to load it. `docker rm -f drift-cpu` stops the CPU model. `docker rm -f drift-vllm` stops the GPU model.



## Final project (Folio)

Deliverables are in `Submissions/Final/`.

- `Final/olap_queries.sql` (also `Code/mysql/queries.sql`)
- `Final/schema_load.sql`
- Deck, talking points, summary, evidence map: `Team6_Final_*`
- Recording runbook: `Final/Team6_Final_RecordingNotes.md`

**Demo speaking split:** Mehakpreet presents Q1–Q2 (compliance lead / privacy counsel). Matthew presents Q3–Q4 (health-sector reviewer / domain owners). Q5 pivot is Matthew if time.
