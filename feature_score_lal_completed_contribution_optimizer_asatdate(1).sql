/*
    FEATURE - feature_score_lal_completed_contribution_optimizer_asatdate
    DEV :  Data Science (Lolo/Gavi)
    JIRA : https://restsuper.atlassian.net/browse/CA-5645
    Look-a-Like those members that did completed contribution optimizer.
*/

INSERT INTO
    analytics_ops.feature
    (
        
        feature_name
        , feature_description
        , feature_data_type
        , feature_data_parse_pattern
        , feature_owner
        , feature_active_indicator
        , feature_car_indicator
        , feature_created_date
    )
    VALUES
    (
        
        'feature_score_lal_completed_contribution_optimizer_asatdate'
        , 'Look-a-Like those members that did completed contribution optimizer'
        , 'FLOAT'
        , NULL
        , 'Customer Analytics'
        , TRUE
        , TRUE
        , '2023-12-05'
    )
;

SET timezone TO 'Australia/Sydney';

CREATE OR REPLACE VIEW staging_v.feature_score_lal_completed_contribution_optimizer_asatdate AS
    (
        WITH
            -- Get feature_id from feature name
            params AS
            (
                SELECT
                    feature_id
                FROM
                    analytics_ops_v_200.feature
                WHERE
                    feature_name = 'feature_score_lal_completed_contribution_optimizer_asatdate'
            )
            -- Get records for specified feature
            , ds AS
            (
                SELECT
                    party_id
                    , feature_id
                    , feature_value
                    , feature_timestamp
                FROM
                    yesterday_analytics_ops_v_200.customer_feature_store
                WHERE
                    feature_id IN (
                        SELECT
                            feature_id
                        FROM
                            params
                    )
            )
        SELECT
            party_id
            , feature_id
            , feature_value
            , feature_timestamp
        FROM
            ds
    )
;


CREATE TABLE IF NOT EXISTS staging.feature_score_lal_completed_contribution_optimizer_asatdate
(
          party_id                    VARCHAR(20)   ENCODE ZSTD
        , feature_id                  BIGINT        ENCODE AZ64
        , feature_value               TEXT                  ENCODE ZSTD
        , feature_timestamp           TIMESTAMP     ENCODE AZ64
        , PRIMARY KEY (party_id)
)
DISTKEY
(
          party_id
)
SORTKEY
(
          party_id
        , feature_id
        , feature_timestamp
);

CREATE OR REPLACE VIEW staging_v_200.feature_score_lal_completed_contribution_optimizer_asatdate AS SELECT * FROM staging.feature_score_lal_completed_contribution_optimizer_asatdate;

INSERT INTO
    di_control.model_refresh_step
    (
        model_refresh_step_name
        , target_schema_name
        , data_refresh_mode_id
        , distribute_to_all_nodes
        , distribution_key
        , sort_key
    )
WITH
    new_step AS
    (
        SELECT
            CAST('feature_score_lal_completed_contribution_optimizer_asatdate' AS VARCHAR(256) ) AS model_refresh_step_name
            , CAST('staging' AS                                 VARCHAR(256) ) AS target_schema_name
            , CAST(1 AS                                         INTEGER ) AS data_refresh_mode_id
            , CAST(false AS                                     BOOLEAN ) AS distribute_to_all_nodes
            , CAST('party_id' AS                                VARCHAR(4096)) AS distribution_key
            , CAST('party_id, feature_id, feature_timestamp' AS VARCHAR(4096)) AS sort_key
    )
SELECT
    ns.*
FROM
    new_step AS ns -- New model refresh Step
LEFT JOIN
    di_control.v_model_refresh_step AS cs -- Current model refresh Steps
    ON
        cs.model_refresh_step_name = ns.model_refresh_step_name
        AND cs.target_schema_name = ns.target_schema_name
        AND cs.data_refresh_mode_id = ns.data_refresh_mode_id
        AND cs.distribute_to_all_nodes = ns.distribute_to_all_nodes
        AND (( cs.distribution_key IS NULL AND ns.distribution_key IS NULL) OR cs.distribution_key = ns.distribution_key )
        AND cs.sort_key = ns.sort_key
WHERE
    cs.model_refresh_step_name IS NULL
;
