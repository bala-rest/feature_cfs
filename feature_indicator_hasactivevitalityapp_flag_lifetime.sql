/*
		FEATURE - indicator_HasActiveVitalityApp_Flag_Lifetime
*/

-- STEP 1 : Check if the feature already exists. Comment this step out once you add the file in the Manifest file.
-- SELECT * FROM analytics_ops_v_200.feature WHERE feature_name LIKE '%indicator_HasActiveVitalityApp_Flag_Lifetime%';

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
	  'indicator_HasActiveVitalityApp_Flag_Lifetime'
	, 'Indicator flag if member has successfully activated vitality app.'
	, 'BOOLEAN'
	, null
	, 'DAPR'
	, TRUE
	, TRUE
	, '2019-03-15'
)
;

-- STEP 3 : Create logic to get value of the feature for all customers. Store in staging.

SET timezone TO 'Australia/Sydney';

CREATE OR REPLACE VIEW staging_v.feature_indicator_hasactivevitalityapp_flag_lifetime	 AS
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
                  					feature_name = 'indicator_HasActiveVitalityApp_Flag_Lifetime'
                  		)
                  -- Get the list of member account with successfully activated vitality app.
                  -- logic confirmed with Ehab(2019/03/18)
                  , step1_registered_vitality_app
                        AS
                        (
                            SELECT
                                 vma.member_account_id                       AS member_account_id
                                ,MIN(activation_status_date)                 AS first_transaction_date
                            FROM
                                source_v_200.vitality_member_account         AS vma
                            WHERE
                                vma.activation_status IN ('Active','ACTIVE')
                            GROUP BY
                                vma.member_account_id
                        )
                  -- If the first transaction date is within the last 72 hours then flag the member_account_id as new.
                  -- Get the party_id for the member_account
                , step2_new_account_indicator
                        AS
                        (
                            SELECT
                                  party.party_id AS party_id
                                , CASE
                                    WHEN MAX(mem.first_transaction_date) BETWEEN DATEADD(hour, -72, GETDATE()) AND GETDATE() THEN 'TRUE'
                                    -- for testing in dev we need a longer time frame as we don't have the latest data in dev
                                    -- WHEN MAX(mem.first_transaction_date) BETWEEN DATEADD(day, -30, GETDATE()) AND GETDATE() THEN 'TRUE'
                                    ELSE 'FALSE'
                                  END AS feature_value
                            FROM
                                campaign_ops_v_200.party AS party
                            LEFT JOIN
                                campaign_ops_v_200.member_account_holder    AS mah
                            ON
                                party.party_id = mah.party_id
                            LEFT JOIN
                                step1_registered_vitality_app           AS mem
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
                                step2_new_account_indicator
                        )
        SELECT
                  party_id
                , feature_id
                , feature_value
                , feature_timestamp
        FROM
                last_step_add_feature_id_and_timestamp
);

CREATE TABLE IF NOT EXISTS staging.feature_indicator_hasactivevitalityapp_flag_lifetime	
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

CREATE OR REPLACE VIEW staging_v_200.feature_indicator_hasactivevitalityapp_flag_lifetime	 AS SELECT * FROM staging.feature_indicator_hasactivevitalityapp_flag_lifetime	;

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
				 CAST('feature_indicator_hasactivevitalityapp_flag_lifetime'	AS varchar(256)	) AS model_refresh_step_name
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
-- 6952114 rows in 26 sec
-- TRUNCATE staging.feature_indicator_hasactivevitalityapp_flag_lifetime	;
-- INSERT INTO staging.feature_indicator_hasactivevitalityapp_flag_lifetime	 SELECT * FROM staging_v.feature_indicator_hasactivevitalityapp_flag_lifetime	;
-- ANALYZE staging.feature_indicator_hasactivevitalityapp_flag_lifetime	;
-- SELECT * FROM staging.feature_indicator_hasactivevitalityapp_flag_lifetime	 ORDER BY RANDOM() LIMIT 1000;