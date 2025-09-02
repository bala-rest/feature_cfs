/*
		FEATURE - indicator_atleast3_SuperGuaranteeContributions_Last12Months
*/

-- STEP 1 : Check if the feature already exists. Comment this step out once you add the file in the Manifest file.
-- SELECT * FROM analytics_ops_v_200.feature WHERE feature_name LIKE '%indicator_atleast3_SuperGuaranteeContributions_Last12Months%';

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
	  'indicator_AtLeast3_SuperGuaranteeContributions_Last12Months'
	, 'Indicates whether the party received at least 3 super guarantee contributions in the last 12 months.'
	, 'BOOLEAN'
	, null
	, 'Servian'
	, TRUE
	, TRUE
	, '2018-05-28'
)
;

-- STEP 3 : Create logic to get value of the feature for all customers. Store in staging.

SET timezone TO 'Australia/Sydney';

CREATE OR REPLACE VIEW staging_v.feature_indicator_atleast3_superguaranteecontributions_last12months AS
(
        WITH
                  -- Replace the feature name with the name of your feature
                  step0_get_feature_id
                  		AS
                  		(
                  			SELECT
                  					feature_id
                  			FROM
                  					analytics_ops_v_200.feature
                  			WHERE
                  					feature_name = 'indicator_AtLeast3_SuperGuaranteeContributions_Last12Months'
                  		)
                  -- Create an indicator to show if the member_account received >= 2 SG contributions in the past 12 months.
                  -- Use another feature: count_sg_contributions_last_12_months
                , step1_indicator_AtLeast3_SuperGuaranteeContributions_Last12Months
                        AS
                        (
                            SELECT
                                  party_id
                                , CASE
                                    WHEN feature_value::INTEGER >=3 THEN 'TRUE'
                                    ELSE 'FALSE'
                                  END AS feature_value
                            FROM
                                staging_v_200.feature_count_All_SuperGuaranteeContributions_Last12Months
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
                                step1_indicator_AtLeast3_SuperGuaranteeContributions_Last12Months
                        )
        SELECT
                  party_id
                , feature_id
                , feature_value
                , feature_timestamp
        FROM
                last_step_add_feature_id_and_timestamp
);

CREATE TABLE IF NOT EXISTS staging.feature_indicator_atleast3_superguaranteecontributions_last12months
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

CREATE OR REPLACE VIEW staging_v_200.feature_indicator_atleast3_superguaranteecontributions_last12months AS SELECT * FROM staging.feature_indicator_atleast3_superguaranteecontributions_last12months;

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
				 CAST('feature_indicator_atleast3_superguaranteecontributions_last12months'	AS varchar(256)	) AS model_refresh_step_name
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
-- TRUNCATE staging.feature_indicator_atleast3_superguaranteecontributions_last12months;
-- INSERT INTO staging.feature_indicator_atleast3_superguaranteecontributions_last12months SELECT * FROM staging_v.feature_indicator_atleast3_superguaranteecontributions_last12months;
-- ANALYZE staging.feature_indicator_atleast3_superguaranteecontributions_last12months;
-- SELECT feature_value, count(*) FROM staging.feature_indicator_atleast3_superguaranteecontributions_last12months GROUP BY 1;