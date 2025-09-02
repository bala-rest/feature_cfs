/*
		FEATURE - count_All_Days_SinceJoinedDate
*/

-- STEP 1 : Check if the feature already exists. Comment this step out once you add the file in the Manifest file.
-- SELECT * FROM analytics_ops_v_200.feature WHERE feature_name LIKE '%count_All_Days_SinceJoinedDate%';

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
	  'count_All_Days_SinceJoinedDate'
	, 'Difference in days between the date that a member joined REST and current date. If the joined date is null, then set this to 0.'
	, 'INTEGER'
	, null
	, 'Servian'
	, TRUE
	, TRUE
	, '2018-08-01'
)
;

-- STEP 3 : Create logic to get value of the feature for all customers. Store in staging.

CREATE OR REPLACE VIEW staging_v.feature_count_all_days_sincejoineddate AS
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
                  					feature_name = 'count_All_Days_SinceJoinedDate'
                  		)
                  -- Calculate the number of days between joined date and current date
                  -- Joined date of a member is the first joined date of all his accounts
                  , step1_get_joined_days
                        AS
                        (
                            SELECT
                                party.party_id AS party_id
                              , CASE
                                  WHEN MAX(ma.account_joined_date) <= '1800-01-01' THEN 0
                                  ELSE COALESCE(DATEDIFF(day, MIN(ma.account_joined_date), (SELECT my_current_date FROM step0_get_current_date)),0)
                                END::TEXT AS feature_value
                            FROM
                              campaign_ops_v_200.party AS party
                            LEFT JOIN
                              campaign_ops_v_200.member_account_holder AS mah
                            ON
                              party.party_id = mah.party_id
                            LEFT JOIN
                              campaign_ops_v_200.member_account AS ma
                            ON
                              mah.member_account_id = ma.member_account_id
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
                                step1_get_joined_days
                        )
        SELECT
                  party_id
                , feature_id
                , feature_value
                , feature_timestamp
        FROM
                last_step_add_feature_id_and_timestamp
);

CREATE TABLE IF NOT EXISTS staging.feature_count_all_days_sincejoineddate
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

CREATE OR REPLACE VIEW staging_v_200.feature_count_all_days_sincejoineddate AS SELECT * FROM staging.feature_count_all_days_sincejoineddate;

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
				 CAST('feature_count_all_days_sincejoineddate'	AS varchar(256)	) AS model_refresh_step_name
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
-- 6952114 rows in 20 sec
-- TRUNCATE staging.feature_count_all_days_sincejoineddate;
-- INSERT INTO staging.feature_count_all_days_sincejoineddate SELECT * FROM staging_v.feature_count_all_days_sincejoineddate;
-- ANALYZE staging.feature_count_all_days_sincejoineddate;
-- SELECT * FROM staging.feature_count_all_days_sincejoineddate ORDER BY random() LIMIT 1000;