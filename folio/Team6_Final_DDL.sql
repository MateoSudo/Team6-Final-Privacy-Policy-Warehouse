-- Team 6, Milestone 2. MySQL 8.
-- Grain of fact_policy_snapshot: one row per privacy-policy snapshot
-- for a site, identified by the site and the capture date.
-- Grain of fact_parameter_annotation: one row per GKC-CI parameter
-- on an annotated snapshot.
-- dim_date and dim_site are conformed across the two facts.
-- Family stays a column of dim_parameter, so the model is not snowflaked.
-- Run this file on an empty database. It drops its own tables first so a
-- rerun starts from the same empty state.

SET NAMES utf8mb4;
SET FOREIGN_KEY_CHECKS = 0;

DROP TABLE IF EXISTS etl_reject;
DROP TABLE IF EXISTS sum_snapshot_year;
DROP TABLE IF EXISTS fact_parameter_annotation;
DROP TABLE IF EXISTS fact_policy_snapshot;
DROP TABLE IF EXISTS bridge_site_category;
DROP TABLE IF EXISTS dim_group;
DROP TABLE IF EXISTS dim_parameter;
DROP TABLE IF EXISTS dim_ease;
DROP TABLE IF EXISTS dim_category;
DROP TABLE IF EXISTS dim_site;
DROP TABLE IF EXISTS dim_date;
DROP TABLE IF EXISTS staging_text_hash;
DROP TABLE IF EXISTS staging_annotation;
DROP TABLE IF EXISTS staging_snapshot;
DROP TABLE IF EXISTS staging_site;

SET FOREIGN_KEY_CHECKS = 1;

CREATE TABLE staging_site (
    site_id      INT NOT NULL,
    domain       VARCHAR(255) NOT NULL,
    norm         VARCHAR(255) NOT NULL,
    categories   VARCHAR(500) NOT NULL,
    n_snapshots  INT NOT NULL,
    gkc_groups   VARCHAR(255) NULL,
    PRIMARY KEY (site_id)
) ENGINE=InnoDB;

CREATE TABLE staging_snapshot (
    snapshot_id            INT NOT NULL,
    site_id                INT NOT NULL,
    domain                 VARCHAR(255) NOT NULL,
    categories             VARCHAR(500) NULL,
    release_year           SMALLINT NOT NULL,
    phase                  CHAR(1) NOT NULL,
    capture_stamp          CHAR(14) NOT NULL,
    capture_year           SMALLINT NOT NULL,
    capture_month          SMALLINT NOT NULL,
    capture_day            SMALLINT NOT NULL,
    capture_quarter        SMALLINT NOT NULL,
    file_type              VARCHAR(16) NOT NULL,
    parked_domain          TINYINT NOT NULL,
    cross_domain_redirect  TINYINT NOT NULL,
    classifier_probability DOUBLE NOT NULL,
    source_rank            INT NULL,
    flesch_kincaid         DOUBLE NULL,
    flesch_ease            VARCHAR(32) NULL,
    policy_length          INT NOT NULL,
    sha1                   CHAR(40) NOT NULL,
    text_changed           TINYINT NOT NULL,
    gkc_file               VARCHAR(255) NULL,
    PRIMARY KEY (snapshot_id)
) ENGINE=InnoDB;

CREATE TABLE staging_annotation (
    load_order       INT NOT NULL AUTO_INCREMENT,
    snapshot_id      INT NOT NULL,
    gkc_file         VARCHAR(255) NOT NULL,
    gkc_group        VARCHAR(64) NOT NULL,
    parameter_name   VARCHAR(64) NOT NULL,
    family           VARCHAR(64) NOT NULL,
    sentence_prompts INT NOT NULL,
    valued           INT NOT NULL,
    na_count         INT NOT NULL,
    malformed        INT NOT NULL,
    tag_mismatch     INT NOT NULL,
    PRIMARY KEY (load_order)
) ENGINE=InnoDB;

-- SHA-1 of the normalized policy text, one row per snapshot, written by
-- Code/normalize_text.py. The text itself is never loaded.
CREATE TABLE staging_text_hash (
    snapshot_id INT NOT NULL,
    norm_sha1   CHAR(40) NOT NULL,
    PRIMARY KEY (snapshot_id)
) ENGINE=InnoDB;

-- Date hierarchy: day -> month -> quarter -> half -> year.
-- Quarters nest inside half-years (A = Jan-Jun, B = Jul-Dec), matching
-- the Princeton-Leuven phase split. year_month, year_quarter, and year_half
-- are year-qualified hierarchy members; month_num and quarter_num alone
-- repeat every year and do not roll up on their own.
-- Type 0: generated once from the calendar range 1998-01-01 to 2019-12-31,
-- not from the capture dates in the facts, and never updated.
-- date_key -1 is the Unknown member. full_date is the natural key.
CREATE TABLE dim_date (
    date_key     INT NOT NULL AUTO_INCREMENT,
    full_date    DATE NULL,
    day_of_month SMALLINT NOT NULL,
    month_num    SMALLINT NOT NULL,
    month_name   VARCHAR(16) NOT NULL,
    quarter_num  SMALLINT NOT NULL,
    half_phase   CHAR(1) NOT NULL,
    cal_year     SMALLINT NOT NULL,
    `year_month` INT NOT NULL,
    `year_quarter` INT NOT NULL,
    `year_half`  CHAR(5) NOT NULL,
    PRIMARY KEY (date_key),
    UNIQUE KEY uq_date_full (full_date)
) ENGINE=InnoDB;

-- Type 2 on file_type. A new file type closes the open row and inserts
-- another. effective_date, end_date, and is_current are the Type 2 columns.
-- domain is Type 1: a corrected spelling overwrites every version.
-- site_key -1 is the Unknown member. site_id is the natural key.
CREATE TABLE dim_site (
    site_key       INT NOT NULL AUTO_INCREMENT,
    site_id        INT NULL,
    domain         VARCHAR(255) NOT NULL,
    file_type      VARCHAR(16) NOT NULL,
    effective_date DATE NOT NULL,
    end_date       DATE NOT NULL,
    is_current     TINYINT NOT NULL,
    PRIMARY KEY (site_key),
    UNIQUE KEY uq_site_version (site_id, effective_date)
) ENGINE=InnoDB;

-- Category names split out of the semicolon-packed source string.
-- Type 1: a corrected name overwrites the row.
-- category_key -1 is the Unknown member.
CREATE TABLE dim_category (
    category_key  INT NOT NULL AUTO_INCREMENT,
    category_name VARCHAR(64) NOT NULL,
    PRIMARY KEY (category_key),
    UNIQUE KEY uq_category_name (category_name)
) ENGINE=InnoDB;

-- One row per site version and category. weight is 1/n so a weighted
-- sum counts each snapshot once. This is a bridge, not a fact.
-- Category membership is Type 1: the source holds one undated category
-- string per site, so there is no category history to version.
CREATE TABLE bridge_site_category (
    site_key     INT NOT NULL,
    category_key INT NOT NULL,
    weight       DECIMAL(10, 8) NOT NULL,
    PRIMARY KEY (site_key, category_key),
    CONSTRAINT fk_bridge_site FOREIGN KEY (site_key) REFERENCES dim_site (site_key),
    CONSTRAINT fk_bridge_category FOREIGN KEY (category_key) REFERENCES dim_category (category_key)
) ENGINE=InnoDB;

-- The word form of readability. The number stays a fact measure.
-- Type 0: codes and labels are fixed, loaded once, and never updated.
-- ease_code is the natural key. ease_label is a display attribute.
-- ease_key -1, code UNKNOWN, receives a blank source value.
CREATE TABLE dim_ease (
    ease_key   INT NOT NULL AUTO_INCREMENT,
    ease_code  VARCHAR(32) NOT NULL,
    ease_label VARCHAR(32) NOT NULL,
    PRIMARY KEY (ease_key),
    UNIQUE KEY uq_ease_code (ease_code)
) ENGINE=InnoDB;

-- Hierarchy: parameter -> family. family is a column, not a snowflaked table.
-- Type 0: the GKC-CI parameter set is fixed. parameter_key -1 is Unknown.
CREATE TABLE dim_parameter (
    parameter_key  INT NOT NULL AUTO_INCREMENT,
    parameter_name VARCHAR(64) NOT NULL,
    family         VARCHAR(64) NOT NULL,
    PRIMARY KEY (parameter_key),
    UNIQUE KEY uq_parameter_name (parameter_name)
) ENGINE=InnoDB;

-- The folder a GKC-CI file was read from. Type 0: codes and names are fixed.
-- group_code is the natural key. group_name is a display attribute.
-- group_key -1 is Unknown.
CREATE TABLE dim_group (
    group_key  INT NOT NULL AUTO_INCREMENT,
    group_code VARCHAR(64) NOT NULL,
    group_name VARCHAR(64) NOT NULL,
    PRIMARY KEY (group_key),
    UNIQUE KEY uq_group_code (group_code)
) ENGINE=InnoDB;

-- Degenerate dimensions: snapshot_id, sha1, and norm_sha1.
-- Every foreign key is NOT NULL. A missing member uses the Unknown row.
-- text_changed compares the raw sha1 with the site's previous capture.
-- substantive_change compares the normalized-text hash the same way.
-- A formatting-only change is text_changed - substantive_change.
CREATE TABLE fact_policy_snapshot (
    snapshot_id            INT NOT NULL,
    site_key               INT NOT NULL,
    date_key               INT NOT NULL,
    ease_key               INT NOT NULL,
    sha1                   CHAR(40) NOT NULL,
    norm_sha1              CHAR(40) NOT NULL,
    policy_length          INT NOT NULL,
    flesch_kincaid         DOUBLE NULL,
    alexa_rank             INT NULL,
    classifier_probability DOUBLE NOT NULL,
    text_changed           TINYINT NOT NULL,
    substantive_change     TINYINT NOT NULL,
    cross_domain_redirect  TINYINT NOT NULL,
    parked_domain          TINYINT NOT NULL,
    annotated              TINYINT NOT NULL,
    PRIMARY KEY (snapshot_id),
    CONSTRAINT fk_snap_site FOREIGN KEY (site_key) REFERENCES dim_site (site_key),
    CONSTRAINT fk_snap_date FOREIGN KEY (date_key) REFERENCES dim_date (date_key),
    CONSTRAINT fk_snap_ease FOREIGN KEY (ease_key) REFERENCES dim_ease (ease_key)
) ENGINE=InnoDB;

CREATE TABLE fact_parameter_annotation (
    snapshot_id      INT NOT NULL,
    parameter_key    INT NOT NULL,
    site_key         INT NOT NULL,
    date_key         INT NOT NULL,
    group_key        INT NOT NULL,
    sentence_prompts INT NOT NULL,
    valued           INT NOT NULL,
    na_count         INT NOT NULL,
    malformed        INT NOT NULL,
    tag_mismatch     INT NOT NULL,
    PRIMARY KEY (snapshot_id, parameter_key),
    CONSTRAINT fk_ann_snapshot FOREIGN KEY (snapshot_id) REFERENCES fact_policy_snapshot (snapshot_id),
    CONSTRAINT fk_ann_parameter FOREIGN KEY (parameter_key) REFERENCES dim_parameter (parameter_key),
    CONSTRAINT fk_ann_site FOREIGN KEY (site_key) REFERENCES dim_site (site_key),
    CONSTRAINT fk_ann_date FOREIGN KEY (date_key) REFERENCES dim_date (date_key),
    CONSTRAINT fk_ann_group FOREIGN KEY (group_key) REFERENCES dim_group (group_key)
) ENGINE=InnoDB;


-- Summary table for the year roll-up. Filled after the snapshot fact loads.
-- Reading this table avoids re-aggregating 2,196 fact rows on every BQ1a run.
CREATE TABLE sum_snapshot_year (
    cal_year         SMALLINT NOT NULL,
    snapshots        INT NOT NULL,
    raw_changes      INT NOT NULL,
    substantive      INT NOT NULL,
    formatting_only  INT NOT NULL,
    PRIMARY KEY (cal_year)
) ENGINE=InnoDB;

-- Rows the load did not accept, with a reason. Nothing is dropped silently.
CREATE TABLE etl_reject (
    reject_id    INT NOT NULL AUTO_INCREMENT,
    source_table VARCHAR(32) NOT NULL,
    source_key   VARCHAR(128) NOT NULL,
    reason_code  VARCHAR(32) NOT NULL,
    detail       VARCHAR(255) NOT NULL,
    PRIMARY KEY (reject_id),
    UNIQUE KEY uq_reject (source_table, source_key, reason_code)
) ENGINE=InnoDB;

-- Natural-key lookups used while the facts are loaded.
-- uq_date_full, uq_site_version, uq_category_name, uq_ease_code,
-- uq_parameter_name, and uq_group_code are declared above.

-- Fact foreign keys. The roll-up filters and groups on the date key,
-- and each orphan check joins on one of these.
CREATE INDEX ix_snap_date ON fact_policy_snapshot (date_key);
CREATE INDEX ix_snap_site ON fact_policy_snapshot (site_key);
CREATE INDEX ix_snap_ease ON fact_policy_snapshot (ease_key);

-- The dice fixes a category and a year. category_key is the second
-- column of the bridge primary key, so it needs its own index.
CREATE INDEX ix_bridge_category ON bridge_site_category (category_key);

CREATE INDEX ix_ann_date ON fact_parameter_annotation (date_key);
CREATE INDEX ix_ann_site ON fact_parameter_annotation (site_key);
CREATE INDEX ix_ann_parameter ON fact_parameter_annotation (parameter_key);
CREATE INDEX ix_ann_group ON fact_parameter_annotation (group_key);

-- The Type 2 lookup is site_id plus a date that falls inside the version.
CREATE INDEX ix_site_lookup ON dim_site (site_id, effective_date, end_date);

-- Year-qualified hierarchy members for roll-up and drill-down.
CREATE INDEX ix_date_year_quarter ON dim_date (`year_quarter`);
CREATE INDEX ix_date_year_half ON dim_date (`year_half`);
CREATE INDEX ix_date_year_month ON dim_date (`year_month`);
