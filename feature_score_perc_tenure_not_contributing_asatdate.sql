/*
		FEATURE - feature_score_perc_tenure_not_contributing_asatdate
		DEV :  Josh Overett
		JIRA : CA-2062
		Takes the days between contribution spans, where they are above the threshold set in the buffer_days parameter, and the days between the last contribution and the current date
		Then uses the sum of those days as the numerator and the number of days since the first contribution as the denominator
		To derive the percentage of time a member has not received SG since joining
*/


INSERT INTO
    analytics_ops.feature
(
      feature_name
    ,feature_description
    ,feature_data_type
    ,feature_data_parse_pattern
    ,feature_owner
    ,feature_active_indicator
    ,feature_car_indicator
    ,feature_created_date
)
VALUES
(
     'feature_score_perc_tenure_not_contributing_asatdate'
    ,'The variable indicates the percentage of time members have not contributed SG since joining'
    ,'BOOLEAN'
    ,null
    ,'Customer Analytics'
    ,TRUE
    ,TRUE
    ,'2020-10-28'
)
;

SET timezone TO 'Australia/Sydney';

CREATE OR REPLACE VIEW staging_v.feature_score_perc_tenure_not_contributing_asatdate AS
(
    WITH
        -- Replace the feature name with the name of your feature if needed
        step0_get_feature_id
            AS
                (
                    SELECT
                            feature_id
                    FROM
                            analytics_ops_v_200.feature
                    WHERE
                            feature_name = 'feature_score_perc_tenure_not_contributing_asatdate'
                )
        -- Set parameter table
        ,step1_parameter_tbl
            AS
                (
                    SELECT
                        -29                                                         AS buffer_days --should be negative
                        , CURRENT_DATE                                              AS curr_date
                )
        -- Get transaction history grouped by member and contribution end date
        ,step2_transaction_history
            AS
                (
                    SELECT
                        member_account_id
                        , contribution_date
                        , MIN(contribution_start_date)                              AS contribution_start_date
                    FROM
                        operational_model_v_200.member_transaction
                    JOIN 
                        step1_parameter_tbl ON TRUE
                    AND
                        aaspire_account_type_code = 'EMPLOYER'
                    AND
                        aaspire_transaction_group_code = '*CTR'
                    AND
                        contribution_date <= curr_date
                    GROUP BY
                        member_account_id
                        , contribution_date
                )
        -- Get members leading and lagging contribution dates for each contribution period
        ,step3_transaction_w_windows
            AS
                (
                    SELECT
                         member_account_id
                        ,contribution_date
                        ,contribution_start_date
                        ,LAG(contribution_date,1) OVER (PARTITION BY member_account_id ORDER BY contribution_date)           AS end_last_period
                        ,LEAD(contribution_start_date,1) OVER (PARTITION BY member_account_id ORDER BY contribution_date)    AS start_following_period
                        ,LEAD(contribution_start_date,2) OVER (PARTITION BY member_account_id ORDER BY contribution_date)    AS start_following_period2
                        ,LEAD(contribution_start_date,3) OVER (PARTITION BY member_account_id ORDER BY contribution_date)    AS start_following_period3
                    FROM
                        step2_transaction_history
                )
        -- Coalesce leading dates for each contribution period
        ,step4_transaction_w_start
            AS
                (
                    SELECT
                         member_account_id
                        ,contribution_date
                        ,LEAST(contribution_start_date,start_following_period,start_following_period2,start_following_period3) AS contribution_start_date
                        ,end_last_period
                    FROM
                        step3_transaction_w_windows
                )
        -- Group to get members first and last contribution dates
        ,step5_first_contr_dates
            AS
                (
                    SELECT
                         member_account_id
                        ,MIN(contribution_start_date)                                  AS first_contribution
                        ,MAX(contribution_date)                                        AS last_contribution
                    FROM
                        step2_transaction_history
                    GROUP BY
                        member_account_id
                )
        -- Get contribution dates to compare each contribution period the the one before and add buffer days
        ,step6_contr_start_date
            AS
                (
                    SELECT
                         member_account_id
                        ,DATE_ADD('DAY',buffer_days,contribution_start_date)::DATE     AS contribution_start_date
                        ,end_last_period
                    FROM
                        step4_transaction_w_start
                    JOIN
                        step1_parameter_tbl ON TRUE
                )
        -- Calculate the days not contributing for contribution periods which aren't concurrent
        ,step7_days_not_contributing
            AS
                (
                    SELECT
                        member_account_id
                        ,CASE 
                                WHEN contribution_start_date <= end_last_period
                         THEN
                            0
                         ELSE
                            CAST(DATEDIFF(DAY, end_last_period, contribution_start_date) AS INTEGER) - buffer_days
                         END                                                         AS days_not_contr
                    FROM
                        step6_contr_start_date
                    JOIN
                        step1_parameter_tbl ON TRUE
                )
        -- Join the contribution periods with the members first contribution and calc the days since first contribution
        ,step8_joined_data
            AS
                (
                    SELECT
                         fcd.member_account_id
                        ,first_contribution
                        ,last_contribution
                        ,DATEDIFF(Day,last_contribution,curr_date)                    AS days_since_last
                        ,CAST(DATEDIFF(DAY, first_contribution, curr_date) AS NUMERIC) AS days_start_to_end
                        ,COALESCE(days_not_contr,0)                                    AS days_not_contr
                    FROM
                        step5_first_contr_dates                                         AS fcd
                    INNER JOIN
                        step7_days_not_contributing                                     AS dnc
                    ON
                        fcd.member_account_id = dnc.member_account_id
                    JOIN
                        step1_parameter_tbl ON TRUE
                )
        -- Group to sum the days not contributing
        ,step9_sum_days_not_contr
            AS
                (
                    SELECT
                         member_account_id
                        ,first_contribution
                        ,last_contribution
                        ,days_start_to_end
                        ,days_since_last
                        ,CAST(SUM(days_not_contr) AS NUMERIC)                          AS days_not_contr
                    FROM
                        step8_joined_data
                    GROUP BY
                        member_account_id
                        ,days_start_to_end
                        ,days_since_last
                        ,first_contribution
                        ,last_contribution
                )
        -- Add days since last contribution to sum of days not contributing
        ,step10_add_days
            AS
                (
                    SELECT
                         member_account_id
                        ,first_contribution
                        ,last_contribution
                        ,days_start_to_end
                        ,days_not_contr + days_since_last                              AS days_not_contributing
                    FROM
                        step9_sum_days_not_contr
                )
        -- Output the percent of days not contributing over the days since first contribution
        ,step11_final_value_calculation
            AS
                (
                    SELECT
                         member_account_id
                        ,first_contribution
                        ,last_contribution
                        ,days_not_contributing / NULLIF(days_start_to_end,0)                     AS perc_not_contributing
                    FROM
                        step10_add_days
                )
        -- Get the party ID from member_account_id
        ,step12_jointoget_party_id
            AS
                (
                    SELECT
                         party_id
                        ,perc_not_contributing                                          AS feature_value
                    FROM
                        step11_final_value_calculation                                  AS step1
                    LEFT JOIN
                        campaign_ops_v_200.member_account_holder                        AS mah
                    ON
                        step1.member_account_id = mah.member_account_id
                    AND 
                        primary_party_member_account_indicator = 'true'
                    WHERE 
                        party_id IS NOT NULL
                )
        -- Add timestamp and other boiler plate stuff
        ,step13_last_step_add_feature_id_and_timestamp
            AS
                (
                    SELECT
                         party_id
                        ,(SELECT feature_id FROM step0_get_feature_id)          AS feature_id
                        ,feature_value
                        ,getdate() AS feature_timestamp
                    FROM
                        step12_jointoget_party_id
                )

            SELECT
                 party_id
                ,feature_id
                ,feature_value
                ,feature_timestamp
            FROM
                step13_last_step_add_feature_id_and_timestamp 

);

CREATE TABLE IF NOT EXISTS staging.feature_score_perc_tenure_not_contributing_asatdate
(
          party_id              VARCHAR(20)     ENCODE ZSTD
        , feature_id            BIGINT          ENCODE AZ64
        , feature_value         TEXT            ENCODE ZSTD
        , feature_timestamp     TIMESTAMP       ENCODE AZ64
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

CREATE OR REPLACE VIEW staging_v_200.feature_score_perc_tenure_not_contributing_asatdate AS SELECT * FROM staging.feature_score_perc_tenure_not_contributing_asatdate;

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
         CAST('feature_score_perc_tenure_not_contributing_asatdate'  AS varchar(256) ) AS model_refresh_step_name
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