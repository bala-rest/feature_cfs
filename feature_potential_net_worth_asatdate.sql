/*
		FEATURE - feature_potential_net_worth_asatdate
		DEV :  Josh Overett
		JIRA :https://restsuper.atlassian.net/browse/CA-2315
		The estimated potential net worth for each member based on income, time to retirement, interest and balance.
*/


INSERT INTO
	analytics_ops.feature
(
	 feature_name
	,feature_description
	,feature_data_type
	,feature_data_parse_pattern
	,feature_owner
	,feature_active_indicator
	,feature_car_indicator
	,feature_created_date
)
VALUES
(
	 'feature_potential_net_worth_asatdate'
	,'The most recent estimated potential net worth of member'
	,'DATE'
	,null
	,'Customer Analytics'
	,TRUE
	,TRUE
	,'2020-12-10'
)
;

SET timezone TO 'Australia/Sydney';

CREATE OR REPLACE VIEW staging_v.feature_potential_net_worth_asatdate AS
(
	WITH
		-- Get feature_id from feature name
			get_feature_id
				AS
					(
						SELECT
							feature_id
						FROM
							analytics_ops_v_200.feature
						WHERE
							feature_name = 'feature_potential_net_worth_asatdate'
					)
		-- Set parameter table
			,parameter_tbl
				AS
					(
						SELECT
							  1.1                                                       AS income_variance_limit --percentage amount that average income can be from median income
							, CURRENT_DATE                                              AS curr_date
							, CAST(DATE_ADD('MONTH',-1,DATE_TRUNC('MONTH', CURRENT_DATE)) AS DATE) AS mon_start_date
							, DATE_ADD('YEAR',-3,CURRENT_DATE)                          AS cutoff_year
							, 67                                                        AS retirement_age
							, 0.05                                                      AS compound_rate
							, CASE WHEN EXTRACT(MONTH FROM CURRENT_DATE) <= 6 THEN
									DATE_ADD('MONTHS', -6, DATE_TRUNC('YEAR', CURRENT_DATE))
								ELSE
									DATE_ADD('MONTHS', 6, DATE_TRUNC('YEAR', CURRENT_DATE))
								END                                                     AS financial_year_start
					)
		-- Get estimated incomes for members
			,income_by_member
				AS
					(
						SELECT 
							party_id
							,feature_value                                             AS estimated_income
						FROM 
							staging.feature_estimated_income_asatdate
					)
		-- Get age and current balances
			,age_balance
				AS
					(
						SELECT
							member_account_id
							, member_age
							, GREATEST(member_account_balance,0)                        AS member_account_balance
							, retirement_age
							, GREATEST(retirement_age - member_age,0)                   AS working_years_remaining
						FROM
							staging.member_account_monthly                              AS mam
						JOIN
							parameter_tbl ON TRUE
						WHERE
							month_start_date = mon_start_date
					)
		-- Calculate potential net worth
			,net_worth
				AS
					(
						SELECT
							mah.member_account_id
							--, member_account_balance + 
							--    (working_years_remaining * estimated_income * sg_rate)    AS potential_net_worth
							, (member_account_balance * ((1 + compound_rate)^working_years_remaining)) +
								(
									(estimated_income * sg_rate) * 
									(((1 + compound_rate)^working_years_remaining) - 1) /
									(compound_rate)
								)                                                       AS potential_net_worth_w_interest
						FROM
							income_by_member                                            AS ibm
						LEFT JOIN
							campaign_ops_v_200.member_account_holder                    AS mah
						ON
							ibm.party_id = mah.party_id
						AND 
							primary_party_member_account_indicator = 'true'
						LEFT JOIN
							age_balance                                                 AS ab
						ON
							mah.member_account_id = ab.member_account_id
						CROSS JOIN
							parameter_tbl                                               AS par
						INNER JOIN
							source_v_200.ref_estimated_income_sg_rate                   AS sgx
						ON
							par.financial_year_start = sgx.financial_year_start
					)
		-- Join party_id, feature_value and timestamp to estimated income
			,net_worth_by_party
				AS
					(
						SELECT
							party_id
							,(SELECT feature_id FROM get_feature_id)                        AS feature_id
							,potential_net_worth_w_interest                                 AS feature_value
							,getdate()                                                      AS feature_timestamp
						FROM
							net_worth                                                       AS nw
						LEFT JOIN
							campaign_ops_v_200.member_account_holder                        AS mah
						ON
							nw.member_account_id = mah.member_account_id
						AND 
							primary_party_member_account_indicator = 'true'
						WHERE 
							party_id IS NOT NULL
					)
						SELECT
							party_id
							,feature_id
							,feature_value
							,feature_timestamp
						FROM
							net_worth_by_party
);

CREATE TABLE IF NOT EXISTS staging.feature_potential_net_worth_asatdate
(
		  party_id                    VARCHAR(20)   ENCODE ZSTD
		, feature_id                  BIGINT        ENCODE AZ64
		, feature_value               TEXT          ENCODE ZSTD
		, feature_timestamp           TIMESTAMP     ENCODE AZ64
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

CREATE OR REPLACE VIEW staging_v_200.feature_potential_net_worth_asatdate AS SELECT * FROM staging.feature_potential_net_worth_asatdate;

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
					 CAST('feature_potential_net_worth_asatdate'  AS varchar(256) ) AS model_refresh_step_name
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