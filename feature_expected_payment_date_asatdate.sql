/*
		FEATURE - feature_expected_payment_date_asatdate
		DEV :  Josh Overett and Deepesh Sharma
		JIRA :https://restsuper.atlassian.net/browse/DAPRS-1130
		The date indicates a member's next expected regular SG contribution. Takes into account the frequency of payment and payment schedules.
*/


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
	  'feature_expected_payment_date_asatdate'
	, 'The date indicates the next expected regular sg payment of member'
	, 'DATE'
	, null
	, 'Customer Analytics'
	, TRUE
	, TRUE
	, '2020-01-07'
)
;

SET timezone TO 'Australia/Sydney';

CREATE OR REPLACE VIEW staging_v.feature_expected_payment_date_asatdate AS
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
							feature_name = 'feature_expected_payment_date_asatdate'
					)
	-- Get SG stopping table parameters including allowance factor and date which you want to check whether SG payments have stopped for
			,step1_sg_stop_parameter
				AS
					(
						SELECT
						 0.5 AS allowance
						,CURRENT_DATE  AS sg_stop_check_date
					)
	-- Get SG contributions from member transactions table
			,step2_transactions_raw
				AS
					(
						SELECT 
							 member_account_id
							,employer_account_id
							,CAST(GREATEST(contribution_date,authorised_date) AS DATE)		AS combined_date
							,contribution_date
							,authorised_date
							,effective_date
							,aaspire_transaction_group_code
							,aaspire_account_type_code
							,transaction_amount 
							,sg_stop_check_date
						FROM 
							operational_model_v_200.member_transaction 
						JOIN 
							step1_sg_stop_parameter ON TRUE
						WHERE 
							aaspire_transaction_group_code = '*CTR'
						AND
							aaspire_account_type_code = 'EMPLOYER'
						AND
							contribution_date <= sg_stop_check_date
					
					)
		-- Groups the transactions by member, employer and date to aggregate multiple payments on same day
			,step3_transactions_grouped
				AS
					(
						SELECT 
							member_account_id
							, employer_account_id
							, combined_date
							, MAX(contribution_date)										AS contribution_date
							, MAX(authorised_date)											AS authorised_date
							, MAX(effective_date)											AS effective_date
							, SUM(transaction_amount)										AS transaction_amount
						FROM
							step2_transactions_raw
						GROUP BY 
							member_account_id
							, employer_account_id
							, combined_date
					)
			
		-- Get SG contributions with rownumbers by date
			,step4_transactions_with_rownums
				AS
					(
						SELECT 
							ROW_NUMBER() OVER (PARTITION BY member_account_id ORDER BY combined_date DESC) AS r
							, member_account_id
							, employer_account_id
							, combined_date
							, contribution_date
							, authorised_date
							, effective_date
							, transaction_amount 
						FROM 
							step3_transactions_grouped
					)
					
		-- List of members with less than 4 contributions
			,step5_less_than_4
				AS
					(
						SELECT 
							member_account_id
							, employer_account_id
							, COUNT(1) 													AS number_of_contributions
						FROM
							step4_transactions_with_rownums
						GROUP BY 
							member_account_id
							, employer_account_id
						HAVING 
							number_of_contributions < 4
					)
		-- Get only latest three SG contributions
			,step6_last_3
				AS
					(
						SELECT 
							 tr.member_account_id
							,tr.employer_account_id
							,tr.combined_date
							,tr.transaction_amount
							,CASE WHEN
								tr.r = 1
								THEN
								tr.transaction_amount
							 END 													AS last_transaction_amt
							,CASE WHEN
								tr.r = 1
								THEN
								tr.combined_date
							 END 													AS last_transaction_date
							,CASE WHEN
								tr.r = 2
								THEN
								tr.transaction_amount
							 END 													AS second_transaction_amt
							,CASE WHEN
								tr.r = 2
								THEN
								tr.combined_date
							 END 													AS second_transaction_date
							,CASE WHEN
								tr.r = 3
								THEN
								tr.transaction_amount
							 END 													AS third_transaction_amt
							,CASE WHEN
								tr.r = 3
								THEN
								tr.combined_date
							 END 													AS third_transaction_date
							, tr.r
						FROM 
							step4_transactions_with_rownums tr
						LEFT JOIN
							step5_less_than_4 lt
						ON 
							 tr.member_account_id = lt.member_account_id
						WHERE
							 tr.r <= 3
						AND
							 lt.number_of_contributions IS NULL
					) 
		-- Get employer's last payment date
			,step6B_employer_last_payment_date
				AS
					(
						SELECT 
							 employer_account_id
							,MAX(CAST(GREATEST(contribution_date,authorised_date) AS DATE))		AS last_payment_date
						FROM 
							operational_model_v_200.member_transaction 
						JOIN 
							step1_sg_stop_parameter ON TRUE
						WHERE 
							aaspire_transaction_group_code = '*CTR'
						AND
							aaspire_account_type_code = 'EMPLOYER'
						AND
							contribution_date <= sg_stop_check_date
						GROUP BY 
							employer_account_id
						HAVING
							COUNT(DISTINCT member_account_id) > 5
					) 
		-- Group by member and employer to get transaction totals and estimated_income for each employee with at least 3 SG contributions
			,full_table
				AS
					(
						SELECT 
							 member_account_id
							,employer_account_id 
							,COUNT(1) 														AS cnt
							,MAX(last_transaction_date) 									AS last_transaction_day
							,MAX(second_transaction_date) 									AS second_transaction_day
							,MAX(third_transaction_date) 									AS third_transaction_day
							,SUM(transaction_amount) 										AS sum_transaction_amount
							,MAX(last_transaction_amt) 									    AS last_transaction_amnt
							,MAX(second_transaction_amt) 									AS second_transaction_amnt
							,MAX(third_transaction_amt) 									AS third_transaction_amnt
							,DATEDIFF(day,third_transaction_day,last_transaction_day) 		AS contribution_span
							,last_transaction_day - second_transaction_day					AS first_contr_timegap
							,second_transaction_day - third_transaction_day				    AS second_contr_timegap
							,MAX(step1_sg_stop_parameter.allowance) 						AS buffer
							,MAX(step1_sg_stop_parameter.sg_stop_check_date) 				AS sg_stop_check_dte
							,CASE 
								WHEN 
									first_contr_timegap >= 6 AND first_contr_timegap <= 8
									AND second_contr_timegap >= 6 AND second_contr_timegap <= 8
								THEN 
									'weekly'
								WHEN 
									first_contr_timegap >= 13 AND first_contr_timegap <= 15
									AND second_contr_timegap >= 13 AND second_contr_timegap <= 15
								THEN 
									'fortnightly'
								WHEN
									first_contr_timegap >= 21 AND first_contr_timegap <= 38
									AND second_contr_timegap >= 21 AND second_contr_timegap <= 38
								THEN 
									'monthly'
								WHEN
									first_contr_timegap >= 56 AND first_contr_timegap <= 64
									AND second_contr_timegap >= 56 AND second_contr_timegap <= 64
								THEN 
									'bi-monthly'
								WHEN
									first_contr_timegap >= 80 AND first_contr_timegap <= 100
									AND second_contr_timegap >= 80 AND second_contr_timegap <= 100
								THEN
									'quarterly'
								ELSE
									'not_regular'
							END																AS contribution_freq
						,CASE 
								WHEN 
									contribution_freq = 'weekly'
								THEN 
									sum_transaction_amount / 3 / 7 * 365 / 0.095
								WHEN
									contribution_freq = 'fortnightly'
								THEN 
									sum_transaction_amount / 3 / 14 * 365 / 0.095
								WHEN
									contribution_freq = 'monthly'
								THEN 
									sum_transaction_amount / 3 * 12 / 0.095
								WHEN
									contribution_freq = 'bi-monthly'
								THEN 
									sum_transaction_amount / 3 * 6 / 0.095
								WHEN
									contribution_freq = 'quarterly'
								THEN
									sum_transaction_amount / 3 * 4 / 0.095
								ELSE
									0
							END																AS estimated_income
						,CASE 
								WHEN
									contribution_freq = 'not_regular'
								THEN
									DATE_ADD('DAY', CAST((first_contr_timegap + second_contr_timegap) AS INTEGER), last_transaction_day)
								ELSE
									DATE_ADD('DAY', CAST(first_contr_timegap AS INTEGER), last_transaction_day)
							END 														AS expected_payment_date
						,CASE 
								WHEN
									contribution_freq = 'not_regular'
								THEN
									CAST((first_contr_timegap + second_contr_timegap) * buffer AS INTEGER)
								ELSE
									CAST(first_contr_timegap * buffer AS INTEGER)
							END 														AS expected_payment_allowance
						,CASE 
								WHEN 
									DATE_ADD('DAY', expected_payment_allowance, expected_payment_date) < sg_stop_check_dte
									OR
									DATE_ADD('MONTH', 6, last_transaction_day) < sg_stop_check_dte --6 month sense check
								THEN 
									1
								ELSE
									0
							END																AS sg_stopping
						FROM 
							step6_last_3
						JOIN 
							step1_sg_stop_parameter ON TRUE
						GROUP BY 
							 member_account_id
							,employer_account_id
						HAVING 
							cnt = 3
					)
		-- Select relevant columns
			,full_table_transformed
				AS
					(
						SELECT 
							 member_account_id
							, last_transaction_day
							, CASE 
								WHEN
									last_transaction_day = last_payment_date
								THEN
									DATE_ADD('DAYS', 30, expected_payment_date)
								ELSE
									expected_payment_date 
								END 														AS expected_payment_date
							, contribution_freq
							, sg_stopping
						FROM 
							full_table ft
						JOIN 
							step6B_employer_last_payment_date lpd
						ON 
							ft.employer_account_id = lpd.employer_account_id
					)
		-- get the party ID from member_account_id.
			,step7_jointoget_party_id
				AS
					(
						SELECT
							party_id
							,expected_payment_date 											AS feature_value
						FROM
							full_table_transformed 											AS step1
						LEFT JOIN
							campaign_ops_v_200.member_account_holder 						AS mah
						ON
							step1.member_account_id = mah.member_account_id
						AND 
							primary_party_member_account_indicator = 'true'
						WHERE 
						party_id IS NOT NULL
					)
		-- add timestamp and other boiler plate stuff
			,last_step_add_feature_id_and_timestamp
				AS
					(
						SELECT
							 party_id
							,(SELECT feature_id FROM step0_get_feature_id) 					AS feature_id
							,feature_value
							,getdate() 														AS feature_timestamp
						FROM
							step7_jointoget_party_id
					)

						SELECT
							 party_id
							,feature_id
							,feature_value
							,feature_timestamp
						FROM
							last_step_add_feature_id_and_timestamp   

);

CREATE TABLE IF NOT EXISTS staging.feature_expected_payment_date_asatdate
(
          party_id                    VARCHAR(20)	ENCODE ZSTD
        , feature_id                  BIGINT		ENCODE AZ64
        , feature_value               TEXT         	ENCODE ZSTD
        , feature_timestamp           TIMESTAMP		ENCODE AZ64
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

CREATE OR REPLACE VIEW staging_v_200.feature_expected_payment_date_asatdate AS SELECT * FROM staging.feature_expected_payment_date_asatdate;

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
					 CAST('feature_expected_payment_date_asatdate'  AS varchar(256) ) AS model_refresh_step_name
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



