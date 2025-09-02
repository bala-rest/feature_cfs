/*
		FEATURE - group_All_RolloverInTransactions_SinceJoinedDate
*/

-- STEP 1 : Check if the feature already exists. Comment this step out once you add the file in the Manifest file.
-- SELECT * FROM analytics_ops_v_200.feature WHERE feature_name LIKE '%group_All_RolloverInTransactions_SinceJoinedDate%';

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
	  'group_All_RolloverInTransactions_SinceJoinedDate'
	, 'Indicates the consolidation behaviour of a member: no_previous_cons means the member never did a rollover in transaction before, cons_last_90_days means the last time the customer did a rollover in transaction was less than 90 days ago, cons_last_year means the last time the customer did a rollover in transaction was less than one year ago, cons_plus_1_year means the last time the customer did a rollover in transaction was more than one year ago. The customer activity store contains data since the historic cut off date (2015-06-30 23:59:59).'
	, 'VARCHAR(128)'
	, null
	, 'Servian'
	, TRUE
	, TRUE
	, '2018-08-29'
)
;

-- STEP 3 : Create logic to get value of the feature for all customers. Store in staging.

CREATE OR REPLACE VIEW staging_v.feature_group_all_rolloverinttransactions_sincejoineddate AS
(
        WITH
                  step0_get_current_date 
                        AS 
                        (
                            SELECT DATEADD('day', 1, max(start_dtts::DATE))::DATE AS my_current_date
                            FROM di_control.v_model_refresh_event
                        )
                  -- Replace the feature name with the name of your feature if needed.
                , step0_get_feature_id
                  		AS
                  		(
                  			SELECT
                  					feature_id
                  			FROM
                  					analytics_ops_v_200.feature
                  			WHERE
                  					feature_name = 'group_All_RolloverInTransactions_SinceJoinedDate'
                  		)
                  -- Get days since last consolidation date.
                , step1_get_days_since_last_consol_date
                        AS
                        (
                            SELECT
                                party_id AS party_id
                              , COALESCE(DATEDIFF(day,feature_value::DATE, (SELECT my_current_date FROM step0_get_current_date)),0) AS days
                            FROM
                              staging_v_200.feature_last_consolidation_date_asatdate
                        )
                  -- Create the groups.
                , step2_group_consolidations
                        AS
                        (
                            SELECT
                                  party_id AS party_id
                                , CASE
                                    WHEN days > 0 AND days < 90     THEN 'cons_last_90_days'
                                    WHEN days >= 90 AND days < 365  THEN 'cons_last_year'
                                    WHEN days >= 365                THEN 'cons_plus_1_year'
                                    ELSE 'no_previous_cons'
                                  END AS feature_value
                            FROM
                                step1_get_days_since_last_consol_date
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
                                step2_group_consolidations
                        )
        SELECT
                  party_id
                , feature_id
                , feature_value
                , feature_timestamp
        FROM
                last_step_add_feature_id_and_timestamp
);

CREATE TABLE IF NOT EXISTS staging.feature_group_all_rolloverinttransactions_sincejoineddate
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

CREATE OR REPLACE VIEW staging_v_200.feature_group_all_rolloverinttransactions_sincejoineddate AS SELECT * FROM staging.feature_group_all_rolloverinttransactions_sincejoineddate;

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
				 CAST('feature_group_all_rolloverinttransactions_sincejoineddate'	AS varchar(256)	) AS model_refresh_step_name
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
-- 6952114 rows in 15 sec
-- TRUNCATE staging.feature_group_all_rolloverinttransactions_sincejoineddate;
-- INSERT INTO staging.feature_group_all_rolloverinttransactions_sincejoineddate SELECT * FROM staging_v.feature_group_all_rolloverinttransactions_sincejoineddate;
-- ANALYZE staging.feature_group_all_rolloverinttransactions_sincejoineddate;
-- SELECT * FROM staging.feature_group_all_rolloverinttransactions_sincejoineddate ORDER BY RANDOM() LIMIT 1000;