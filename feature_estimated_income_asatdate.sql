/*
        FEATURE - feature_estimated_income_asatdate
        DEV :  Josh Overett
        JIRA :https://restsuper.atlassian.net/browse/CA-2248
        The estimated income for each member uses the best aggregation of available estimates for the member over time.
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
      'feature_estimated_income_asatdate'
    , 'The most recent estimated income of member'
    , 'DATE'
    , null
    , 'Customer Analytics'
    , TRUE
    , TRUE
    , '2020-12-10'
)
;

SET timezone TO 'Australia/Sydney';

CREATE OR REPLACE VIEW staging_v.feature_estimated_income_asatdate AS
(
    WITH
        -- Get feature_id from feature name
            get_feature_id
                AS
                    (
                        SELECT
                            feature_id
                        FROM
                            analytics_ops_v_200.feature
                        WHERE
                            feature_name = 'feature_estimated_income_asatdate'
                    )
        -- Set parameter table
            ,parameter_tbl
                AS
                    (
                        SELECT
                            1.1                                                         AS income_variance_limit --percentage amount that average income can be from median income
                            , CURRENT_DATE                                              AS curr_date
                            , CAST(DATE_ADD('MONTH',-1,DATE_TRUNC('MONTH', CURRENT_DATE)) AS DATE) AS mon_start_date
                            , DATE_ADD('YEAR',-3,CURRENT_DATE)                          AS cutoff_year
                    )
        -- Get all estimated incomes by month
            ,member_incomes
                AS
                    (
                        SELECT
                            member_account_id
                            ,month_start_date
                            ,month_end_dtts
                            ,estimated_income
                        FROM
                            staging_v_200.member_account_monthly_step3d_estimated_income
                    ) 
        -- Aggregate incomes by member for the last 3 years
            ,income_aggregates
                AS
                    (
                        SELECT
                            member_account_id
                            ,COUNT(1) AS months_with_sg
                            ,MAX(month_start_date) AS last_sg_date
                            ,MEDIAN(estimated_income) AS median_income
                            ,AVG(estimated_income) AS avg_income
                        FROM
                            member_incomes
                        JOIN
                            parameter_tbl ON TRUE
                        WHERE
                            month_start_date >= cutoff_year
                        GROUP BY
                            member_account_id
                    )
        -- Aggregate incomes by member for all time
            ,all_time_median
                AS
                    (
                        SELECT
                            member_account_id
                            ,MEDIAN(estimated_income) AS all_time_median_income
                        FROM
                            member_incomes
                        GROUP BY
                            member_account_id
                    )
        -- Get last income for each member provided it was within 3 years
            ,last_income
                AS
                    (
                        SELECT
                            member_account_id
                            ,month_start_date
                            ,estimated_income                                               AS last_income
                            , ROW_NUMBER() OVER (PARTITION BY member_account_id ORDER BY month_start_date DESC NULLS LAST) AS r
                        FROM
                            member_incomes
                        JOIN
                            parameter_tbl ON TRUE
                        WHERE
                            month_start_date >= cutoff_year
                    )
        -- Use last income if income variance is low and use median if variance is high or no income estimate in last 3 years
            ,incomes_joined
                AS
                    (
                        SELECT
                            ei.member_account_id
                            , CASE
                                WHEN
                                    avg_income BETWEEN median_income / income_variance_limit AND median_income * income_variance_limit
                                AND
                                    months_with_sg > 3 -- Condition 1 - No outlier and enough estimates
                                THEN
                                    last_income
                                ELSE
                                    COALESCE(median_income,all_time_median_income) --Condition 2 - Not enough recent estimates or outlier
                                END                                                     AS estimated_income
                            , months_with_sg
                        FROM
                            member_incomes                                              AS ei
                        JOIN
                            parameter_tbl ON TRUE
                        LEFT JOIN
                            income_aggregates                                           AS ia
                        ON
                            ei.member_account_id = ia.member_account_id
                        LEFT JOIN
                            all_time_median                                             AS at
                        ON
                            ei.member_account_id = at.member_account_id
                        LEFT JOIN
                            last_income                                                 AS li
                        ON
                            ei.member_account_id = li.member_account_id
                        AND
                            li.r = 1
                    )
        -- Group to get 1 value per member
            ,income_by_member
                AS
                    (
                        SELECT 
                            member_account_id
                            , estimated_income
                        FROM 
                            incomes_joined
                        GROUP BY
                            member_account_id
                            , estimated_income
                    )
        -- Join party_id, feature_value and timestamp to estimated income
            ,income_by_party
                AS
                    (
                        SELECT
                            party_id
                            ,(SELECT feature_id FROM get_feature_id)                        AS feature_id
                            ,estimated_income                                               AS feature_value
                            ,getdate()                                                      AS feature_timestamp
                        FROM
                            income_by_member                                                AS ibm
                        LEFT JOIN
                            campaign_ops_v_200.member_account_holder                        AS mah
                        ON
                            ibm.member_account_id = mah.member_account_id
                        AND 
                            primary_party_member_account_indicator = 'true'
                        WHERE 
                        party_id IS NOT NULL
                    )
                        SELECT
                            party_id
                            ,feature_id
                            ,feature_value
                            ,feature_timestamp
                        FROM
                            income_by_party
);

CREATE TABLE IF NOT EXISTS staging.feature_estimated_income_asatdate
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

CREATE OR REPLACE VIEW staging_v_200.feature_estimated_income_asatdate AS SELECT * FROM staging.feature_estimated_income_asatdate;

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
    new_step
        AS
            (
                SELECT
                     CAST('feature_estimated_income_asatdate'  AS varchar(256) ) AS model_refresh_step_name
                    ,CAST('staging'                                     AS varchar(256) ) AS target_schema_name
                    ,CAST(1                                         AS integer    ) AS data_refresh_mode_id
                    ,CAST(false                                       AS boolean    ) AS distribute_to_all_nodes
                    ,CAST('party_id'                              AS varchar(4096)) AS distribution_key
                    ,CAST('party_id, feature_id, feature_timestamp'     AS varchar(4096)) AS sort_key
            )
SELECT
    ns.*
FROM
    new_step                  AS ns -- New model refresh Step
LEFT JOIN
    di_control.v_model_refresh_step       AS cs -- Current model refresh Steps
ON
                        cs.model_refresh_step_name  = ns.model_refresh_step_name
    AND                 cs.target_schema_name   = ns.target_schema_name
    AND                 cs.data_refresh_mode_id   = ns.data_refresh_mode_id
    AND                 cs.distribute_to_all_nodes  = ns.distribute_to_all_nodes
    AND ((cs.distribution_key IS NULL AND ns.distribution_key IS NULL) OR cs.distribution_key   = ns.distribution_key     )
    AND                 cs.sort_key             = ns.sort_key
WHERE
    cs.model_refresh_step_name IS NULL
;