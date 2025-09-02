/*
		FEATURE - feature_segment_asatdate
		DEV :  Josh Overett
		JIRA :  https://restsuper.atlassian.net/browse/CA-1596
		The letter A,B,C or D indicates the segment that the member has been grouped into by the linear model based on their age, balance, tenure and other characteristics.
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
	  'feature_segment_asatdate'
	, 'The segment letter A, B, C or D denotes the members segment based on age, balance and other factors'
	, 'VARCHAR(128)'
	, null
	, 'Customer Analytics'
	, TRUE
	, TRUE
	, '2020-04-20'
)
;

SET timezone TO 'Australia/Sydney';

CREATE OR REPLACE VIEW staging_v.feature_segment_asatdate AS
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
						feature_name = 'feature_segment_asatdate'
				)
	-- Set date parameter as the month from which the member details will be pulled
		,step1_segment_parameter
			AS
				(
					SELECT
						CAST(DATEADD('MONTH',-1,DATE_TRUNC('MONTH',CURRENT_DATE)) AS DATE) 								AS segment_month_start_date
				)
	-- Get member details from member_account_tables
		,step2_member_party_base_asatdate
			AS
				(
					SELECT
						p.party_id
						, mah.member_account_id
						, mah.member_id
						, mah.primary_party_member_account_indicator
						, fma.member_age 																				AS member_age
						, fma.member_account_balance																	AS member_current_balance
						, fma.member_tenure_years 																		AS member_tenure_years
						, CASE WHEN fma.months_since_last_employer_contribution <= 12 THEN 1 ELSE 0 END 				AS sg_contribution_12m
						, CASE WHEN dma.gender = 'M' THEN 1 ELSE 0 END 													AS gender_indicator
						, CASE WHEN dma.member_access_registered_indicator = 'YES' THEN 1 ELSE 0 END 					AS member_access_registered_indicator
						, CASE WHEN dma.member_has_mobile_indicator = 'YES' THEN 1 ELSE 0 END 							AS member_has_mobile_indicator
						, CASE WHEN dma.member_app_registered_indicator = 'YES' THEN 1 ELSE 0 END 						AS member_app_registered_indicator
						, CASE WHEN dma.member_has_insurance_cover_indicator = 'YES' THEN 1 ELSE 0 END 					AS member_has_insurance_cover_indicator
						, CASE WHEN dma.member_has_death_cover_indicator = 'YES' THEN 1 ELSE 0 END 						AS member_has_death_cover_indicator
						, CASE WHEN dma.member_has_total_permanent_disability_cover_indicator = 'YES' THEN 1 ELSE 0 END AS member_has_total_permanent_disability_cover_indicator
						, CASE WHEN dma.member_has_income_protection_cover_indicator = 'YES' THEN 1 ELSE 0 END 			AS member_has_income_protection_cover_indicator
						, CASE WHEN dma.member_has_voluntary_insurance_cover_indicator = 'YES' THEN 1 ELSE 0 END 		AS member_has_voluntary_insurance_cover_indicator
						, fma.consolidation_member_indicator 															AS consolidation_member_indicator
						, CASE WHEN fma.estimated_income < 25000 THEN '0to25K'
							WHEN fma.estimated_income < 50000 THEN '25Kto50K' 
							WHEN fma.estimated_income < 75000 THEN '50Kto75K'
							WHEN fma.estimated_income < 100000 THEN '75Kto100K'
							WHEN fma.estimated_income >= 100000 THEN '+100K' ELSE
							'Unknown' END 																	AS income_band
					FROM 
						campaign_ops_v_200.party																		AS p
					INNER JOIN
						campaign_ops_v_200.member_account_holder														AS mah
					ON
						p.party_id = mah.party_id
					INNER JOIN
						reporting_model_v_200.d_member_account 															AS dma
					ON
						mah.member_account_id = dma.member_account_id
					INNER JOIN 
						reporting_model_v_200.f_member_account 															AS fma
					ON
						dma.member_account_surrogate_key = fma.member_account_surrogate_key
					JOIN
						step1_segment_parameter ON TRUE
					WHERE
						fma.month_start_date = segment_month_start_date
				--	AND
				--		member_account_financially_active_indicator = 1
				)
	-- Sum additional contributions in the last 12 months
		,step3_sum_additional_contributions
			AS
				(
					SELECT
						mpb.member_account_id
						,mpb.party_id
						,SUM(transaction_amount)  AS sum_additional_contribution_12m
					FROM
						step2_member_party_base_asatdate 																AS mpb
					INNER JOIN
						operational_model_v_200.member_transaction 														AS mt
					ON
						mpb.member_account_id = mt.member_account_id
					INNER JOIN
						operational_model_v_200.member_transaction_classification_h 									AS mtc
					ON
						mt.aaspire_transaction_group_code = mtc.aaspire_transaction_group_code
					AND
						mt.aaspire_transaction_type_code = mtc.aaspire_transaction_type_code
					AND
						mt.aaspire_transaction_subtype_code = mtc.aaspire_transaction_subtype_code
					AND
						mt.aaspire_transaction_reason_code = mtc.aaspire_transaction_reason_code
					AND
						mt.aaspire_account_type_code = mtc.aaspire_account_type_code
					JOIN
						step1_segment_parameter ON TRUE
					WHERE
						mtc.transaction_type IN ('Employer Contribution','Spouse Contribution','Voluntary Contributions')
					AND
						mtc.transaction_subtype IN ('Salary Sacrifice','Salsac','N/A')
					AND
						mtc.transaction_flow_direction = 'Inflow'
					AND
						mt.transaction_amount > 0
					AND
						COALESCE(mt.authorised_date, mt.contribution_date) 
						BETWEEN
							add_months(segment_month_start_date, -12)
						AND
							segment_month_start_date
					GROUP BY
						mpb.member_account_id
						,mpb.party_id
				)
	-- Flag for members with additional contributions in the last 12 months
		,step4_flag_additional_contributions
			AS
				(
					SELECT 
						mpb.member_account_id
						,mpb.party_id
						,MAX(CASE 
								WHEN ac.member_account_id IS NOT NULL 
								THEN 1 
								ELSE 0
							END) 																						AS additional_contribution_12m
					FROM 
						step2_member_party_base_asatdate 																AS mpb
					LEFT JOIN 
						step3_sum_additional_contributions 																AS ac 
					ON 
						mpb.member_account_id = ac.member_account_id
					GROUP BY 
						mpb.member_account_id
						,mpb.party_id
				)
	-- Combine all variables into one table by joining additional contributions flag
		,step5_full_table
			AS
				(
					SELECT
						mpb.party_id
						, mpb.member_account_id
						, mpb.member_id
						, mpb.member_age
						, mpb.member_current_balance
						, mpb.member_tenure_years
						, mpb.sg_contribution_12m
						, mpb.gender_indicator
						, mpb.member_access_registered_indicator
						, mpb.member_has_mobile_indicator
						, mpb.member_app_registered_indicator
						, mpb.member_has_insurance_cover_indicator
						, mpb.member_has_death_cover_indicator
						, mpb.member_has_total_permanent_disability_cover_indicator
						, mpb.member_has_income_protection_cover_indicator
						, mpb.member_has_voluntary_insurance_cover_indicator
						, ac.additional_contribution_12m
						, mpb.consolidation_member_indicator
						, mpb.income_band
					FROM
						step2_member_party_base_asatdate 																AS mpb
					LEFT JOIN
						step4_flag_additional_contributions 															AS ac
					ON
						mpb.member_account_id = ac.member_account_id
				)
	-- Multiply the variables by coefficients from linear model generated by the R program
		,step6_multiply_by_coefficients
			AS
				(
					SELECT a.*
						,1 																								AS A
						,exp(   -15.9518577719674 
									-- Intercept
								+0.395279748908036 
												*member_age 
								+0.0000463621258714234  
												*member_current_balance 
								+0.175144079555506  
												*member_tenure_years 
								-0.387897190014772 
												*sg_contribution_12m
								-0.337849495269537  
												*gender_indicator 
								-0.364854840249766 
												*member_access_registered_indicator 
								-0.37497281393976  
												 *member_has_mobile_indicator 
								+0.0704070289515579  
												 *member_app_registered_indicator
								-1.78094119639236  
												 *member_has_insurance_cover_indicator 
								+2.06859747135531  
												 * member_has_death_cover_indicator 
								-0.95584387327887  
												 *member_has_total_permanent_disability_cover_indicator
								+0.988268979613535  
												*member_has_income_protection_cover_indicator 
								-0.449373126511277  
												*member_has_voluntary_insurance_cover_indicator
								-0.0267557322904199  
												*additional_contribution_12m 
								-0.497810165170273  
												*consolidation_member_indicator 
								+2.21648990427362  
												*(case when income_band = '0to25K' then 1 else 0 end)  
								+1.88381282352138  
												*(case when income_band = '25Kto50K' then 1 else 0 end) 
								+1.18248759576341  
												*(case when income_band = '50Kto75K' then 1 else 0 end)
								+0.779535305188069  
												*(case when income_band = '75Kto100K' then 1 else 0 end) 
								+0.985815527438011  
												*(case when income_band = 'Unknown' then 1 else 0 end)) 				AS B
						,exp(   -16.2451810746707 
									-- Intercept
								+0.35931048449817  
												*member_age 
								+0.0000517940033510523  
												*member_current_balance 
								+0.166652464151983  
												*member_tenure_years 
								+0.132695874262055  
												*sg_contribution_12m
								+0.548054700048218  
												*gender_indicator 
								+0.259239471970285  
												*member_access_registered_indicator 
								+0.341209543709949  
												*member_has_mobile_indicator 
								+0.854224090299459  
												*member_app_registered_indicator
								-0.647938066734611  
												*member_has_insurance_cover_indicator 
								-0.901923272078971  
												* member_has_death_cover_indicator 
								+0.30680725519923  
												*member_has_total_permanent_disability_cover_indicator
								-0.0904944810593696  
												*member_has_income_protection_cover_indicator 
								+0.407002485616399  
												*member_has_voluntary_insurance_cover_indicator
								+0.725559138880637  
												*additional_contribution_12m 
								-0.258105682834835  
												*consolidation_member_indicator 
								+1.12782393633809  
												*(case when income_band = '0to25K' then 1 else 0 end)  
								+0.0966872020967814  
												*(case when income_band = '25Kto50K' then 1 else 0 end) 
								+0.267025202466849  
												*(case when income_band = '50Kto75K' then 1 else 0 end)
								-0.323998921903344  
												*(case when income_band = '75Kto100K' then 1 else 0 end) 
								+0.14223404295458  
												*(case when income_band = 'Unknown' then 1 else 0 end)) 				AS C
						,exp(   -41.580179520253  
									-- Intercept
								+0.97273541848022  
												*member_age 
								+0.0000505491545433731  
												*member_current_balance 
								+0.248222330142123  
												*member_tenure_years 
								-0.536257318409598  
												*sg_contribution_12m
								-0.499630803703451  
												*gender_indicator 
								-0.353019873966419  
												*member_access_registered_indicator 
								-2.58791026414119  
												*member_has_mobile_indicator 
								-0.33490113624172  
												*member_app_registered_indicator
								-2.51334170704636  
												*member_has_insurance_cover_indicator 
								+1.72469319467445  
												* member_has_death_cover_indicator 
								-0.89265601650007  
												*member_has_total_permanent_disability_cover_indicator
								+1.17468876263398  
												*member_has_income_protection_cover_indicator 
								+0.00638472601137132  
												*member_has_voluntary_insurance_cover_indicator
								-0.306220093374886  
												*additional_contribution_12m 
								-0.41664666015724  
												*consolidation_member_indicator 
								+1.03059449174866  
												*(case when income_band = '0to25K' then 1 else 0 end)  
								-0.0158735875227181  
												*(case when income_band = '25Kto50K' then 1 else 0 end) 
								+0.181209308841932  
												*(case when income_band = '50Kto75K' then 1 else 0 end)
								-1.06455211067442  
												*(case when income_band = '75Kto100K' then 1 else 0 end) 
								+0.147845750609369  
												*(case when income_band = 'Unknown' then 1 else 0 end)) 				AS D
					FROM
						step5_full_table 																				AS a
				)
	-- Get the column / segment with the maximum probability for each member
		,step7_get_max
			AS
				(
					SELECT
						a.member_account_id
						, A
						, B
						, C
						, D
						, GREATEST(A,B,C,D) 																			AS max_prob
					FROM
						step6_multiply_by_coefficients																	AS a
				)
	-- Create segment flag based on max probability for each member
		,step8_segment_flag
			AS
				(
					SELECT
						a.member_account_id
						, CASE WHEN A = max_prob THEN 'A' 
							WHEN B = max_prob THEN 'B' 
							WHEN C = max_prob THEN 'C' 
							WHEN D = max_prob THEN 'D' 
							END 																						AS segment
					FROM
						step7_get_max																					AS a
				)
	-- get the party ID from member_account_id.
		,step9_jointoget_party_id
			AS
				(
					SELECT
						party_id
						,segment 																						AS feature_value
					FROM
						step8_segment_flag 																				AS step1
					LEFT JOIN
						campaign_ops_v_200.member_account_holder 														AS mah
					ON
						step1.member_account_id = mah.member_account_id
					AND 
						primary_party_member_account_indicator = 'true'
					WHERE 
					party_id IS NOT NULL
				)
	-- Add timestamp and default boilerplate variables
		,last_step_add_feature_id_and_timestamp
			AS
				(
					SELECT
						 party_id
						,(SELECT feature_id FROM step0_get_feature_id) 													AS feature_id
						,feature_value
						,getdate() 																						AS feature_timestamp
					FROM
						step9_jointoget_party_id
				)

					SELECT
						 party_id
						,feature_id
						,feature_value
						,feature_timestamp
					FROM
						last_step_add_feature_id_and_timestamp
);

CREATE TABLE IF NOT EXISTS staging.feature_segment_asatdate
(
		  party_id                    VARCHAR(20)
		, feature_id                  BIGINT
		, feature_value               TEXT 					ENCODE ZSTD
		, feature_timestamp           TIMESTAMP 					ENCODE ZSTD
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

CREATE OR REPLACE VIEW staging_v_200.feature_segment_asatdate AS SELECT * FROM staging.feature_segment_asatdate;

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
					 CAST('feature_segment_asatdate'  AS varchar(256) ) AS model_refresh_step_name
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