/*
		FEATURE - indicator_MoreThan20000_FundsUnderManagement_AsAtDate
*/

-- STEP 1 : Check if the feature already exists. Comment this step out once you add the file in the Manifest file.
-- SELECT * FROM analytics_ops_v_200.feature WHERE feature_name LIKE '%indicator_MoreThan20000_FundsUnderManagement_AsAtDate%';

-- STEP 2 : If the feature doesn't exist (from step 1), insert a row in the feature table. If the feature exists, don't create a replicate. ;)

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
	  'indicator_MoreThan20000_FundsUnderManagement_AsAtDate'
	, 'Indicates if the member has over $20,000 in his current balance, indicated by True or False. If a member has more than one account, the current balance will be the sum of the balance on the accounts. '
	, 'BOOLEAN'
	, null
	, 'Servian'
	, TRUE
	, TRUE
	, '2018-08-29'
)
;

-- STEP 3 : Create logic to get value of the feature for all customers. Store in staging.

SET timezone TO 'Australia/Sydney';

CREATE OR REPLACE VIEW staging_v.feature_indicator_morethan20000_fundsundermanagement_asatdate AS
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
                  					feature_name = 'indicator_MoreThan20000_FundsUnderManagement_AsAtDate'
                  		)
                  -- Get sum of funds per member (sum current balance for each account they have)
                , step1_get_funds
                        AS
                        (
                            SELECT
                                party.party_id AS party_id
                              , party_type.party_type_name AS party_type_name
                              , SUM(COALESCE(ma.member_current_balance,0)) AS funds
                            FROM
                                campaign_ops_v_200.party AS party
                            LEFT JOIN
                                source_v_200.ma_party_type AS party_type
                            ON
                                party.party_type_id = party_type.party_type_id
                            LEFT JOIN
                                campaign_ops_v_200.member_account_holder AS mah
                            ON
                                party.party_id = mah.party_id
                            LEFT JOIN
                                operational_model_v_200.member_account AS ma
                            ON
                                mah.member_account_id = ma.member_account_id
                            GROUP BY
                                party.party_id
                                , party_type.party_type_name
                        )
                  -- Create the indicator
                  , step1_get_indicator
                        AS
                        (
                            SELECT
                                party_id AS party_id
                              , CASE
                                  WHEN party_type_name <> 'Member' THEN 'N/A'
                                  WHEN funds > 20000 THEN 'TRUE'
                                  ELSE 'FALSE'
                                END AS feature_value
                            FROM
                              step1_get_funds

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
                                step1_get_indicator
                        )
        SELECT
                  party_id
                , feature_id
                , feature_value
                , feature_timestamp
        FROM
                last_step_add_feature_id_and_timestamp
);

CREATE TABLE IF NOT EXISTS staging.feature_indicator_morethan20000_fundsundermanagement_asatdate
(
          party_id              VARCHAR(20)		ENCODE ZSTD
        , feature_id            BIGINT			ENCODE AZ64
        , feature_value      	TEXT         	ENCODE ZSTD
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

CREATE OR REPLACE VIEW staging_v_200.feature_indicator_morethan20000_fundsundermanagement_asatdate AS SELECT * FROM staging.feature_indicator_morethan20000_fundsundermanagement_asatdate;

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
				 CAST('feature_indicator_morethan20000_fundsundermanagement_asatdate'	AS varchar(256)	) AS model_refresh_step_name
				,CAST('staging'	                                    AS varchar(256)	) AS target_schema_name
				,CAST(1			                                    AS integer		) AS data_refresh_mode_id
				,CAST(false		                                    AS boolean		) AS distribute_to_all_nodes
				,CAST('party_id'	                        		AS varchar(4096)) AS distribution_key
				,CAST('party_id, feature_id, feature_timestamp'     AS varchar(4096)) AS sort_key
                )
SELECT
	ns.*
FROM
		new_step						      AS ns -- New model refresh Step
	LEFT JOIN
		di_control.v_model_refresh_step       AS cs -- Current model refresh Steps
	ON
											  cs.model_refresh_step_name	= ns.model_refresh_step_name
		AND									cs.target_schema_name		= ns.target_schema_name
		AND									cs.data_refresh_mode_id		= ns.data_refresh_mode_id
		AND									cs.distribute_to_all_nodes	= ns.distribute_to_all_nodes
		AND ((cs.distribution_key IS NULL AND ns.distribution_key IS NULL) OR	cs.distribution_key		= ns.distribution_key			)
		AND									cs.sort_key			        = ns.sort_key
WHERE
	cs.model_refresh_step_name IS NULL
;

-- TESTING
-- 6952114 rows in 5 sec
-- TRUNCATE staging.feature_indicator_morethan20000_fundsundermanagement_asatdate;
-- INSERT INTO staging.feature_indicator_morethan20000_fundsundermanagement_asatdate SELECT * FROM staging_v.feature_indicator_morethan20000_fundsundermanagement_asatdate;
-- ANALYZE staging.feature_indicator_morethan20000_fundsundermanagement_asatdate;
-- SELECT * FROM staging.feature_indicator_morethan20000_fundsundermanagement_asatdate ORDER BY RANDOM() LIMIT 1000;