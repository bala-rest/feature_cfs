/*
		FEATURE - rate_Click_Emails_Last12Months
*/

-- STEP 1 : Check if the feature already exists. Comment this step out once you add the file in the Manifest file.
-- SELECT * FROM analytics_ops_v_200.feature WHERE feature_name LIKE '%rate_Click_Emails_Last12Months%';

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
	  'rate_Click_Emails_Last12Months'
	, 'Number of emails the party clicked on as a percentage of the total number of emails delivered to the party in the last 12 months.'
	, 'INTEGER'
	, null
	, 'Servian'
	, TRUE
	, TRUE
	, '2018-06-12'
)
;

-- STEP 3 : Create logic to get value of the feature for all customers. Store in staging.

CREATE OR REPLACE VIEW staging_v.feature_rate_click_emails_last12months AS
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
                  					feature_name = 'rate_Click_Emails_Last12Months'
                  		)
                    -- Get all delivered treatments
                    -- Indicate if the lead clicked on it
                    -- Get timestamp of the first click (if any)
                  , step1_delivery_and_click_indicator
                      AS
                      (
                        SELECT
                            mkto_acty_d.lead_id AS lead_id
                          , mkto_acty_d.marketo_treatment_id AS marketo_treatment_id
                          , mkto_acty_d.activity_timestamp AS delivered_timestamp
                          , CASE
                              WHEN MIN(mkto_acty_c.activity_timestamp) IS NULL THEN FALSE
                              ELSE TRUE
                            END AS clicked_indicator
                          , MIN(mkto_acty_c.activity_timestamp) AS first_click_timestamp
                        FROM
                          -- Get all email delivered activities from Marketo
                          ( SELECT
                              ma.lead_id
                            , ma.marketo_treatment_id
                            , ma.activity_timestamp
                            FROM
                              campaign_ops_v_200.marketo_activity AS ma
                            LEFT JOIN
                              campaign_ops_v_200.marketo_activity_type AS mat
                            ON
                              ma.marketo_activity_type_id = mat.marketo_activity_type_id
                            WHERE
                              mat.marketo_activity_type_name = 'Email Delivered') AS mkto_acty_d  -- Email delivered
                        LEFT JOIN
                          -- Get all email clicked activities from Marketo
                          ( SELECT
                              ma.lead_id
                            , ma.marketo_treatment_id
                            , ma.activity_timestamp
                            FROM
                              campaign_ops_v_200.marketo_activity AS ma
                            LEFT JOIN
                              campaign_ops_v_200.marketo_activity_type AS mat
                            ON
                              ma.marketo_activity_type_id = mat.marketo_activity_type_id
                            WHERE
                              mat.marketo_activity_type_name = 'Click Email') AS mkto_acty_c -- Email clicked
                        -- Join on lead_id, treatment_id
                        -- and activity_timestamp of the click is higher than the activity_timestamp of the delivery
                        ON
                          mkto_acty_d.lead_id = mkto_acty_c.lead_id
                        AND
                          mkto_acty_d.marketo_treatment_id = mkto_acty_c.marketo_treatment_id
                        AND
                          mkto_acty_d.activity_timestamp < mkto_acty_c.activity_timestamp
                        -- Get only emails delivered within last 12 months
                        WHERE
                          mkto_acty_d.activity_timestamp BETWEEN DATEADD(month, -12, (SELECT my_current_date FROM step0_get_current_date)) AND (SELECT my_current_date FROM step0_get_current_date)
                        GROUP BY
                            mkto_acty_d.lead_id
                          , mkto_acty_d.marketo_treatment_id
                          , mkto_acty_d.activity_timestamp
                      )
                    -- Get party id through Marketo Lead Assignment
                    -- Count number of emails delivered per party
                    -- Count number of emails clicked per party
                  , step2_get_party
                      AS
                      (
                        SELECT
                            party.party_id AS party_id
                          , COUNT(mkto_acty.delivered_timestamp) AS number_of_emails_delivered
                          , COUNT(mkto_acty.first_click_timestamp) AS number_of_emails_clicked
                        FROM
                          campaign_ops_v_200.party AS party
                        LEFT JOIN
                          campaign_ops_v_200.marketo_lead_assignment AS mla
                        ON
                          party.party_id = mla.party_id
                        LEFT JOIN
                          step1_delivery_and_click_indicator AS mkto_acty
                        ON
                          mla.lead_id = mkto_acty.lead_id
                        GROUP BY
                          party.party_id
                      )
                    -- Compute click through rate
                  , step3_party_ctr
                      AS
                      (
                        SELECT
                          party_id
                          , CASE
                            -- When customer never received an email, set click through rate to null.
                            WHEN number_of_emails_delivered = 0 THEN NULL
                            -- When customer never clicked on an email, set click through rate equal to 0.
                            WHEN number_of_emails_clicked = 0 THEN 0
                            -- Else compute click through rate.
                            ELSE ROUND(100*number_of_emails_clicked/number_of_emails_delivered,4)
                            END::VARCHAR AS feature_value
                        FROM
                          step2_get_party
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
                                step3_party_ctr
                        )
        SELECT
                  party_id
                , feature_id
                , feature_value
                , feature_timestamp
        FROM
                last_step_add_feature_id_and_timestamp
);

CREATE TABLE IF NOT EXISTS staging.feature_rate_click_emails_last12months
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

CREATE OR REPLACE VIEW staging_v_200.feature_rate_click_emails_last12months AS SELECT * FROM staging.feature_rate_click_emails_last12months;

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
				 CAST('feature_rate_click_emails_last12months'	AS varchar(256)	) AS model_refresh_step_name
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
-- 6952114 rows in 4 sec
-- TRUNCATE staging.feature_rate_click_emails_last12months;
-- INSERT INTO staging.feature_rate_click_emails_last12months SELECT * FROM staging_v.feature_rate_click_emails_last12months;
-- ANALYZE staging.feature_rate_click_emails_last12months;
-- SELECT * FROM staging.feature_rate_click_emails_last12months ORDER BY random() LIMIT 1000;