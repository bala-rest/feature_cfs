/* New feature in analytics_ops - first_ContributionMade_Date_AsAtDate */

/* STEP 2 - Insert feature metadata. */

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
	  'first_ContributionMade_Date_AsAtDate'
  , 'Date the REST member first made a contribution. Contributions include only rollover in, voluntary contribution, salary sacrifice contribution, co-contribution and super guarantee contribution.'
  , 'DATE'
  , null
  , 'Servian'
  , TRUE
  , TRUE
  , '2018-10-31'
)
;

/* STEP 3 : Create a view with logic to get value of the feature for all customers. */

CREATE OR REPLACE VIEW staging_v.feature_first_contributionmade_date_asatdate AS
(
        WITH
                  -- Replace the feature name with the name of your feature if needed.
                  step0_get_feature_id
                  		AS
                  		(
                  			SELECT
                  					feature_id
                  			FROM
                  					analytics_ops_v_200.feature
                  			WHERE
                  					feature_name = 'first_ContributionMade_Date_AsAtDate'
                  		)
                  -- Get the date of the first transaction for each member account.
                  -- Transaction include rollover in, voluntary contribution, salary sacrifice contribution, co-contribution, super guarantee contribution
                , step1_date_of_first_transaction
                        AS
                        (
                            SELECT
                                  acty.member_account_id        AS member_account_id
                                , MIN(acty.activity_timestamp)  AS first_transaction_date
                            FROM
                                customer_activity_store_v_200.customer_activity         AS acty
                            LEFT JOIN
                                customer_activity_store_v_200.customer_activity_type    AS acty_ty
                            ON
                                acty.customer_activity_type_id = acty_ty.customer_activity_type_id
                            WHERE
                                acty_ty.customer_activity_type IN (
                                    'Rollover In'
                                  , 'Voluntary Contribution'
                                  , 'Salary Sacrifice Contribution'
                                  , 'Co-Contribution'
                                  , 'Super Guarantee Contribution'
                                  )
                            GROUP BY
                                acty.member_account_id
                        )
                  -- Get the party_id for that member_account and min for all accounts (in case a member has multiple accounts).
                , step2_get_party
                        AS
                        (
                            SELECT
                                  party.party_id AS party_id
                                , MIN(mem.first_transaction_date)::DATE AS feature_value
                            FROM
                                campaign_ops_v_200.party AS party
                            LEFT JOIN
                                campaign_ops_v_200.member_account_holder    AS mah
                            ON
                                party.party_id = mah.party_id
                            LEFT JOIN
                                step1_date_of_first_transaction             AS mem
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

CREATE TABLE IF NOT EXISTS staging.feature_first_contributionmade_date_asatdate
(
          party_id              VARCHAR(20)		ENCODE ZSTD
        , feature_id            BIGINT			ENCODE AZ64
        , feature_value         TEXT         	ENCODE ZSTD
        , feature_timestamp     TIMESTAMP		ENCODE AZ64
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

CREATE OR REPLACE VIEW staging_v_200.feature_first_contributionmade_date_asatdate AS SELECT * FROM staging.feature_first_contributionmade_date_asatdate;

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
         CAST('feature_first_contributionmade_date_asatdate'  AS varchar(256) ) AS model_refresh_step_name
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
-- 6952114 inserted rows in 30 sec
-- TRUNCATE staging.feature_first_contributionmade_date_asatdate;
-- INSERT INTO staging.feature_first_contributionmade_date_asatdate SELECT * FROM staging_v.feature_first_contributionmade_date_asatdate;
-- ANALYZE staging.feature_first_contributionmade_date_asatdate;
-- SELECT * FROM staging.feature_first_contributionmade_date_asatdate ORDER BY random() LIMIT 1000;