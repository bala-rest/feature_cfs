/* New feature in analytics_ops - score_1stYearAnniversary_Propensity_AsAtDate */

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
   'score_1stYearAnniversary_Propensity_AsAtDate'
	, 'Score set to 1.'
	, 'REAL'
	, null
	, 'Mark Kim'
	, TRUE
	, FALSE
	, '2018-09-20'
)
;

/* STEP 3 : Create a view with logic to get value of the feature for all customers. */

SET timezone TO 'Australia/Sydney';

CREATE OR REPLACE VIEW staging_v.feature_score_1styearanniversary_propensity_asatdate AS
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
                  					feature_name = 'score_1stYearAnniversary_Propensity_AsAtDate'
                  		)
                  -- Everyone is entitled to the 1st Year Anniversary, hence 'Score of 1' for all.
                , step1_propensity_scoring
                        AS 
                        (
                            SELECT 
                                base.party_id  AS party_id
                                ,'1' AS feature_value
                            FROM 
                          campaign_ops_v_200.party AS base 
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
                                step1_propensity_scoring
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

CREATE TABLE IF NOT EXISTS staging.feature_score_1styearanniversary_propensity_asatdate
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

CREATE OR REPLACE VIEW staging_v_200.feature_score_1styearanniversary_propensity_asatdate AS SELECT * FROM staging.feature_score_1styearanniversary_propensity_asatdate;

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
         CAST('feature_score_1styearanniversary_propensity_asatdate'  AS varchar(256) ) AS model_refresh_step_name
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
-- inserted 7356812 rows in 9 seconds
-- TRUNCATE staging.feature_score_1styearanniversary_propensity_asatdate;
-- INSERT INTO staging.feature_score_1styearanniversary_propensity_asatdate SELECT * FROM staging_v.feature_score_1styearanniversary_propensity_asatdate;
-- ANALYZE staging.feature_score_1styearanniversary_propensity_asatdate;
-- SELECT * FROM staging.feature_score_1styearanniversary_propensity_asatdate ORDER BY party_id LIMIT 1000;