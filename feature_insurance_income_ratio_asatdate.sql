/*
        FEATURE - feature_insurance_income_ratio_asatdate        
        JIRA :https://restsuper.atlassian.net/browse/CA-2895
        This feature gives a ratio of members monthly estimated income to insurance cover.
        Author: Deepesh Sharma
        Created Date: 26/11/2021
        Last Modified By:
        Last Modified Date :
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
      'feature_insurance_income_ratio_asatdate'
    , 'This feature gives a ratio of members monthly estimated income to insurance cover'
    , 'Numeric'
    , null
    , 'Customer Analytics'
    , TRUE
    , TRUE
    , '2021-07-01'
)
;

SET timezone TO 'Australia/Sydney';


CREATE OR REPLACE VIEW staging_v.feature_insurance_income_ratio_asatdate AS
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
                            feature_name = 'feature_insurance_income_ratio_asatdate'
                    )
        --Select Max month start date
             ,max_monthstartdate
                AS
                    (
                        SELECT
                                 max(month_start_date) as month_start_date
                        FROM
                                staging_v_200.member_account_monthly         AS mam
                    )
        -- Get Estimated income
            ,estimated_income
                AS
                    (
                        SELECT
                                 mam.member_account_id
                                ,mam.month_start_date
                                ,mam.estimated_income
                                ,mam.member_account_balance
                                ,mam.member_account_financially_active_indicator
                         FROM
                                staging_v_200.member_account_monthly         AS mam
                         JOIN   
                                max_monthstartdate                           AS max_month
                         ON     
                                mam.month_start_date=max_month.month_start_date
                    )
        -- Join with insurance table
            ,join_insurance
                AS
                    (
                        SELECT
                                 estimated_income.member_account_id
                                ,estimated_income.month_start_date
                                ,estimated_income.estimated_income
                                ,estimated_income.member_account_balance
                                ,estimated_income.member_account_financially_active_indicator
                                ,mi.insurance_insurer_id
                                ,mi.ip_cover_terms
                                ,mi.unk_ip_assessed_cover_amount
                                ,mi.basic_ip_assessed_cover_amount
                                ,mi.vol_ip_assessed_cover_amount
                                ,mi.ip_monthly_unit
                                ,mi.unk_ip_monthly_unit
                                ,mi.basic_ip_monthly_unit
                                ,mi.vol_ip_monthly_unit
                                ,mi.ip_type_change
                                ,mi.ip_unit_change
                                ,b.insurance_status
                        FROM
                                estimated_income
                        JOIN
                                staging_v_200.d_member_insurance_final AS mi
                        ON
                                estimated_income.member_account_id = mi.member_account_id
                        AND
                                estimated_income.month_start_date BETWEEN mi.start_dtts AND mi.end_dtts
                        LEFT JOIN
                                
                                reporting_model_v_200.f_member_insurance as b
                        ON
                                mi.member_insurance_surrogate_key = b.member_insurance_surrogate_key 
                        WHERE
                                b.insurance_status = 'turned on'
                        
                    )
        -- Insurance to income ratio
             ,ratio_insurance_income
                AS
                    (
                        SELECT
                                 member_account_id
                                ,coalesce(basic_ip_assessed_cover_amount,0)     as basic_ip
                                ,coalesce(vol_ip_assessed_cover_amount,0)       as vol_ip
                                ,estimated_income/12                            as est_monthly
                                ,(basic_ip+vol_ip)/est_monthly as ratio
                        FROM
                                join_insurance  
                    )     
            ,ratio_insurance_income_dedup
                AS
                    (
                        SELECT
                                 member_account_id
                                ,max(ratio) as ratio
                        FROM
                                ratio_insurance_income
                        GROUP BY
                                member_account_id  
                    )     
        -- Join party_id, feature_value and timestamp to estimated income
            ,ratio_by_party
                AS
                    (
                        SELECT
                             party_id
                            ,(SELECT feature_id FROM get_feature_id)                        AS feature_id
                            ,ratio                                                          AS feature_value
                            ,getdate()                                                      AS feature_timestamp
                        FROM
                            ratio_insurance_income_dedup                                    AS main
                        LEFT JOIN
                            campaign_ops_v_200.member_account_holder                        AS mah
                        ON
                            main.member_account_id = mah.member_account_id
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
                            ratio_by_party
);


CREATE TABLE IF NOT EXISTS staging.feature_insurance_income_ratio_asatdate
(
          party_id                    VARCHAR(20)   ENCODE ZSTD
        , feature_id                  BIGINT        ENCODE AZ64
        , feature_value               TEXT          ENCODE ZSTD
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

CREATE OR REPLACE VIEW staging_v_200.feature_insurance_income_ratio_asatdate AS SELECT * FROM staging.feature_insurance_income_ratio_asatdate;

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
                     CAST('feature_insurance_income_ratio_asatdate'  AS varchar(256) ) AS model_refresh_step_name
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