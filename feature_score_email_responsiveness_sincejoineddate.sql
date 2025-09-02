/*
		FEATURE - score_email_channel_responsiveness
*/

-- STEP 1 : Check if the feature already exists. Comment this step out once you add the file in the Manifest file.
-- SELECT * FROM analytics_ops_v_200.feature WHERE feature_name LIKE '%score_email_channel_responsiveness%';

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
	  'score_Email_Responsiveness_SinceJoinedDate'
	, 'Score between 0 and 1 that indicates how responsive a customer is to emails.'
	, 'DECIMAL(10,4)'
	, null
	, 'Servian'
	, TRUE
	, TRUE
	, '2018-06-15'
)
;

-- STEP 3 : Create logic to get value of the feature for all customers. Store in staging.

SET timezone TO 'Australia/Sydney';

CREATE OR REPLACE VIEW staging_v.feature_score_email_responsiveness_sincejoineddate AS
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
                  					feature_name = 'score_Email_Responsiveness_SinceJoinedDate'
                  		)
                    -- Get feature: email click through rate last 12 months
                    -- Get feature: email average days to click last 12 months
                  , step1_get_data
                      AS
                      (
                        SELECT
                            base.party_id
                          , ctr.feature_value::REAL AS click_through_rate
                          , dtc.feature_value::REAL AS days_to_click
                        FROM
                          campaign_ops_v_200.party AS base
                        LEFT JOIN
                          staging_v_200.feature_rate_click_emails_last12months AS ctr
                        ON
                          base.party_id = ctr.party_id
                        LEFT JOIN
                          staging_v_200.feature_average_emaildeliveredtoclicked_days_last12months AS dtc
                        ON
                          base.party_id = dtc.party_id
                      )
                    -- Get min and max for click through rate
                    -- Get min and max for average days to click
                  , step2_get_min_max
                      AS
                      (
                        SELECT
                            min(click_through_rate) AS min_click_through_rate
                          , max(click_through_rate) AS max_click_through_rate
                          , min(days_to_click) AS min_days_to_click
                          , max(days_to_click) AS max_days_to_click
                        FROM
                          step1_get_data
                      )
                    -- Normalize click through rate
                    -- Normalize average days to click
                  , step3_normalize
                      AS
                      (
                        SELECT
                              party_id
                            , CASE 
                                -- divide by 0 
                                WHEN (SELECT max_click_through_rate - min_click_through_rate FROM step2_get_min_max) = 0 THEN 0
                                ELSE (click_through_rate - (SELECT min_click_through_rate FROM step2_get_min_max))/(SELECT max_click_through_rate - min_click_through_rate FROM step2_get_min_max) 
                              END AS normalized_click_through_rate
                            , CASE 
                                -- divide by 0 
                                WHEN (SELECT max_days_to_click - min_days_to_click FROM step2_get_min_max) = 0 THEN 0
                                ELSE (days_to_click - (SELECT min_days_to_click FROM step2_get_min_max))/(SELECT max_days_to_click - min_days_to_click FROM step2_get_min_max) 
                              END AS normalized_days_to_click
                        FROM
                          step1_get_data
                      )
                    -- Compute email channel responsiveness score (80% on click through rate & 20% on days to click)
                    -- Inverse days to click score
                    -- When click through rate is 0 then score should be 0 - means they never clicked on an email.
                  , step4_get_email_channel_responsiveness_score
                      AS
                      (
                        SELECT
                              party_id
                            , normalized_click_through_rate
                            , normalized_days_to_click
                            , CASE
                                WHEN normalized_click_through_rate = 0.00 THEN 0
                                ELSE 0.8 * normalized_click_through_rate + 0.2 * (1 - normalized_days_to_click)
                              END::VARCHAR AS feature_value
                        FROM
                          step3_normalize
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
                                step4_get_email_channel_responsiveness_score
                        )
        SELECT
                  party_id
                , feature_id
                , feature_value
                , feature_timestamp
        FROM
                last_step_add_feature_id_and_timestamp
);

CREATE TABLE IF NOT EXISTS staging.feature_score_email_responsiveness_sincejoineddate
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

CREATE OR REPLACE VIEW staging_v_200.feature_score_email_responsiveness_sincejoineddate AS SELECT * FROM staging.feature_score_email_responsiveness_sincejoineddate;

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
				 CAST('feature_score_email_responsiveness_sincejoineddate'	AS varchar(256)	) AS model_refresh_step_name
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

-- 6,952,114 rows in 15 sec
-- TRUNCATE staging.feature_score_email_responsiveness_sincejoineddate;
-- INSERT INTO staging.feature_score_email_responsiveness_sincejoineddate SELECT * FROM staging_v.feature_score_email_responsiveness_sincejoineddate;
-- ANALYZE staging.feature_score_email_responsiveness_sincejoineddate;
-- SELECT * FROM staging.feature_score_email_responsiveness_sincejoineddate ORDER BY random() LIMIT 1000;