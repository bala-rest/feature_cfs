/* 
		FEATURE - Count SG Contributions Last 12 Months
*/

-- STEP 1 : Check if the feature already exists. Comment this step out once you add the file in the Manifest file.
-- SELECT * FROM analytics_ops_v_200.feature WHERE feature_name LIKE '%Count SG Contributions Last 12 Months%';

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
	  'count_All_SuperGuaranteeContributions_Last12Months'
	, 'Counts the number of super guarantee contributions received within the last 12 months.'
	, 'INTEGER'
	, null
	, 'Servian'
	, TRUE
	, TRUE
	, '2018-05-29'
)
;

-- STEP 3 : Create logic to get value of the feature for all customers. Store in staging.

CREATE OR REPLACE VIEW staging_v.feature_count_all_superguaranteecontributions_last12months AS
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
                  					feature_name = 'count_All_SuperGuaranteeContributions_Last12Months'
                  		)
                  -- Count number of super guarantee contributions per member account
                , step1_count_sg_per_member_account
                        AS 
                        (
                            SELECT 
                                  acty.member_account_id                    AS member_account_id
                                , COUNT(DISTINCT acty.customer_activity_id) AS count_All_SuperGuaranteeContributions_Last12Months
                            FROM 
                                customer_activity_store_v_200.customer_activity         AS acty
                            LEFT JOIN 
                                customer_activity_store_v_200.customer_activity_type    AS acty_ty
                            ON 
                                acty.customer_activity_type_id = acty_ty.customer_activity_type_id
                            WHERE 
                                acty_ty.customer_activity_type = 'Super Guarantee Contribution'
                            AND 
                                acty.activity_timestamp BETWEEN DATEADD(month, -12, (SELECT my_current_date FROM step0_get_current_date)) AND (SELECT my_current_date FROM step0_get_current_date)
                            GROUP BY 
                                acty.member_account_id
                        )
                  -- Get the party_id for that member_account and sum for all accounts (in case a member has multiple accounts).
                , step2_regular_sg_contributions_indicator
                        AS 
                        (
                            SELECT 
                                  party.party_id AS party_id
                                , COALESCE(SUM(mem.count_All_SuperGuaranteeContributions_Last12Months),0) AS feature_value
                            FROM 
                                campaign_ops_v_200.party AS party
                            LEFT JOIN 
                                campaign_ops_v_200.member_account_holder    AS mah
                            ON
                                party.party_id = mah.party_id
                            LEFT JOIN 
                                step1_count_sg_per_member_account           AS mem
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
                                step2_regular_sg_contributions_indicator
                        )
        SELECT
                  party_id
                , feature_id
                , feature_value::TEXT
                , feature_timestamp
        FROM
                last_step_add_feature_id_and_timestamp
);

CREATE TABLE IF NOT EXISTS staging.feature_count_all_superguaranteecontributions_last12months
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

CREATE OR REPLACE VIEW staging_v_200.feature_count_all_superguaranteecontributions_last12months AS SELECT * FROM staging.feature_count_all_superguaranteecontributions_last12months;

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
				 CAST('feature_count_all_superguaranteecontributions_last12months'	AS varchar(256)	) AS model_refresh_step_name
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
-- 6952114 rows in 28 sec
-- TRUNCATE staging.feature_count_all_superguaranteecontributions_last12months;
-- INSERT INTO staging.feature_count_all_superguaranteecontributions_last12months SELECT * FROM staging_v.feature_count_all_superguaranteecontributions_last12months;
-- ANALYZE staging.feature_count_all_superguaranteecontributions_last12months;
-- SELECT * FROM staging.feature_count_all_superguaranteecontributions_last12months ORDER BY random() LIMIT 1000;