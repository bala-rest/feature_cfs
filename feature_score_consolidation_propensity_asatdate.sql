/* 
		FEATURE - score_Consolidation_Propensity_AsAtDate
*/

-- STEP 1 : Check if the feature already exists. Comment this step out once you add the file in the Manifest file.
-- SELECT * FROM analytics_ops_v_200.feature WHERE feature_name LIKE '%score_Consolidation_Propensity_AsAtDate%';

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
	  'score_Consolidation_Propensity_AsAtDate'
	, 'Score between 0 and 1 that indicates how likely a customer is to consolidate in the next 30 days.'
	, 'DECIMAL(10,4)'
	, null
	, 'Servian'
	, TRUE
	, TRUE
	, '2018-08-21'
)
;

-- STEP 3 : Create logic to get value of the feature for all customers. Store in staging.

CREATE OR REPLACE VIEW staging_v.feature_score_consolidation_propensity_asatdate AS
(
        WITH
                  step0_get_current_timestamp
                        AS 
                        (
                            SELECT DATEADD('day', 1, max(start_dtts::TIMESTAMP))::TIMESTAMP AS my_current_timestamp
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
                  					feature_name = 'score_Consolidation_Propensity_AsAtDate'
                  		)
                , step1_get_data
                        AS 
                        (
                            SELECT 
                                scores.party_id AS party_id
                              , scores.consolidation_propensity_score::VARCHAR AS feature_value
                              , (SELECT my_current_timestamp FROM step0_get_current_timestamp) AS feature_timestamp
                            FROM 
                              analytics_ops_v_200.model_consolidation_propensity_analytical_scoring AS scores
                        )
                , get_latest_feature_value_yday 
                        AS 
                        (
                            SELECT 
                                max.party_id AS party_id
                              , max.max_feature_timestamp AS feature_timestamp
                              , yday.feature_value::VARCHAR AS feature_value
                            FROM 
                              (
                                SELECT 
                                      party_id
                                    , MAX(feature_timestamp) AS max_feature_timestamp
                                FROM 
                                    yesterday_staging_v_200.feature_score_consolidation_propensity_asatdate
                                GROUP BY 
                                    party_id                                
                              ) AS max 
                            LEFT JOIN 
                              yesterday_staging_v_200.feature_score_consolidation_propensity_asatdate AS yday
                            ON 
                              max.party_id = yday.party_id
                            AND 
                              max.max_feature_timestamp = yday.feature_timestamp
                        )
                , compare_with_yesterday 
                        AS 
                        (
                            -- find all parties with a different score today than yesterday's latest score
                            SELECT 
                                  tday.party_id AS party_id
                                  -- reset feature_id in case yday is different then tday
                                , (SELECT feature_id FROM step0_get_feature_id) AS feature_id
                                , tday.feature_value
                                , tday.feature_timestamp
                            FROM 
                                step1_get_data AS tday 
                            LEFT JOIN 
                                get_latest_feature_value_yday AS yday
                            ON 
                                tday.party_id = yday.party_id
                            AND 
                                tday.feature_value <> yday.feature_value

                            UNION ALL 

                            -- data from yesterday
                            SELECT
                                  party_id
                                , (SELECT feature_id FROM step0_get_feature_id) AS feature_id
                                , feature_value
                                , feature_timestamp
                            FROM 
                                yesterday_staging_v_200.feature_score_consolidation_propensity_asatdate 
                        )
        SELECT
                  party_id
                , feature_id
                , feature_value
                , feature_timestamp
        FROM
                compare_with_yesterday
);

CREATE TABLE IF NOT EXISTS staging.feature_score_consolidation_propensity_asatdate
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

CREATE OR REPLACE VIEW staging_v_200.feature_score_consolidation_propensity_asatdate AS SELECT * FROM staging.feature_score_consolidation_propensity_asatdate;


-- TESTING

-- 2,567,519 rows in 15 sec
-- TRUNCATE staging.feature_score_consolidation_propensity_asatdate;
-- INSERT INTO staging.feature_score_consolidation_propensity_asatdate SELECT * FROM staging_v.feature_score_consolidation_propensity_asatdate;
-- ANALYZE staging.feature_score_consolidation_propensity_asatdate;
-- SELECT * FROM staging.feature_score_consolidation_propensity_asatdate ORDER BY RANDOM() LIMIT 1000;