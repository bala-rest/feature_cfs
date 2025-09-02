/* New feature in analytics_ops - last_GeneralEnquiry_Date_AsAtDate */

/* STEP 2 - Insert feature metadata. */

/*
CHANGE: 15/4 - Zac Moran
This script was returning 0 records due to AND statements in step 1. Updated to OR statements.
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
	  'last_GeneralEnquiry_Date_AsAtDate'
  , 'Last timestamp of General enquiry the party interacted with REST.'
  , 'TIMESTAMP'
  , null
  , 'DAPR'
  , TRUE
  , TRUE
  , '2019-03-14'
)
;

/* STEP 3 : Create a view with logic to get value of the feature for all customers. */

CREATE OR REPLACE VIEW staging_v.feature_last_generalenquiry_date_asatdate AS
(
        WITH
                  step0_get_feature_id
                      AS
                      (
                        SELECT
                            feature_id
                        FROM
                            analytics_ops_v_200.feature
                        WHERE
                            feature_name = 'last_GeneralEnquiry_Date_AsAtDate'
                      )
                  -- Count number of interactions per member account within last 3 years
                  --all the possible I personally deemed to be other than balance, investment, additional contribution
                  --left out Type: 'Other', 'Outbound', 'Third Party', 'Pension'
                  --left out type: 'Rollover' and subtype 'Rollover Out'
                 , step1_date_activity_store
                        AS
                        (
                          SELECT 
                              member_account_id
                              ,MAX(COALESCE(completed_date,opened_date)) AS last_generalenquiry_date_asatdate
                          FROM 
                              operational_model_v_200.customer_enquiry     
                          WHERE 
                              (type ='Advice' AND subtype IN ('Access/Withdrawal', 'Referral', 'Money Solution'))
                          OR (type ='Account Details' AND subtype IN ('Update Details', 'Account Status', 'General', 'Member Number', 'Statement', 'Correspondence enquiry', 'Lost Super',
                           'Account Fees', 'Employment' ))
                          OR (type ='Information' AND subtype IN ('Legislation', 'PDS', 'Fund'))
                          OR (type ='Insurance' AND subtype IN ('Claim'))
                          OR (type ='Member Access' AND subtype = 'General')
                          OR (type ='Rollover' AND subtype = 'Rollover In')
                          AND 
                          (
                              interaction_indicator = 1
                              AND dissatisfied_reason IS NULL
                              AND member_account_id IS NOT NULL
                          )
                          GROUP BY
                                member_account_id
                        )
                  -- Get the party_id for that member_account and sum for all accounts (in case a member has multiple accounts).
                , step2_get_party
                        AS
                        (
                            SELECT
                                  party.party_id AS party_id
                                , MAX(mem.last_generalenquiry_date_asatdate) AS feature_value
                            FROM
                                campaign_ops_v_200.party AS party
                            LEFT JOIN
                                campaign_ops_v_200.member_account_holder    AS mah
                            ON
                                party.party_id = mah.party_id
                            LEFT JOIN
                                step1_date_activity_store                   AS mem
                            ON
                                mem.member_account_id = mah.member_account_id
                            GROUP BY
                                party.party_id
                        )
                  -- Create feature_id using step0 and feature_timestamp.
                , last_step_add_feature_id_and_timestamp
                        AS
                        (
                            SELECT
                                  party_id
                                , (SELECT feature_id FROM step0_get_feature_id) AS feature_id
                                , feature_value
                                , getdate() AS feature_timestamp
                            FROM
                                step2_get_party
                        )
        SELECT
                  party_id
                , feature_id
                , feature_value
                , feature_timestamp
        FROM
                last_step_add_feature_id_and_timestamp
);

/* PRODUCTIONIZE */

CREATE TABLE IF NOT EXISTS staging.feature_last_generalenquiry_date_asatdate
(
          party_id             VARCHAR(20)		ENCODE ZSTD
        , feature_id           BIGINT			ENCODE AZ64
        , feature_value        TEXT         	ENCODE ZSTD
        , feature_timestamp    TIMESTAMP		ENCODE AZ64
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

CREATE OR REPLACE VIEW staging_v_200.feature_last_generalenquiry_date_asatdate AS SELECT * FROM staging.feature_last_generalenquiry_date_asatdate;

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
         CAST('feature_last_generalenquiry_date_asatdate'  AS varchar(256) ) AS model_refresh_step_name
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

-- TESTING
-- inserted 6952114 rows in 30 sec
-- TRUNCATE staging.feature_last_generalenquiry_date_asatdate;
-- INSERT INTO staging.feature_last_generalenquiry_date_asatdate SELECT * FROM staging_v.feature_last_generalenquiry_date_asatdate;
-- ANALYZE staging.feature_last_generalenquiry_date_asatdate;
-- SELECT * FROM staging.feature_last_generalenquiry_date_asatdate ORDER BY RANDOM() LIMIT 1000;