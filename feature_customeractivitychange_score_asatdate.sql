/*
		FEATURE - feature_customeractivitychange_score_asatdate
		DEV :  Deepesh Sharma
		JIRA :https://restsuper.atlassian.net/browse/DAPRS-
		The flag indicated if a member switched investment options.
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
	  'feature_customeractivitychange_score_asatdate'
	, 'The score indicates if a member activity level changes to abnormal low or high level based on historical activity level '
	, 'DECIMAL(10,4)'
	, null
	, 'Customer Analytics'
	, TRUE
	, TRUE
	, '2020-01-14'
)
;

SET timezone TO 'Australia/Sydney';


CREATE OR REPLACE VIEW staging_v.feature_customeractivitychange_score_asatdate AS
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
								feature_name = 'feature_customeractivitychange_score_asatdate'
					)
					
	   -- Get member wise timeseries of customer activity 
			,step2_get_timeseries_activities
				AS
					(
						SELECT 
							member_account_id 
							,date_trunc('month',activity_timestamp) as month_start_activity
							,count(*) as distinct_activity_month
						FROM 
							customer_activity_store_v_200.customer_activity as a
						LEFT JOIN 
							customer_activity_store_v_200.customer_activity_type as b 
						ON 
							a.customer_activity_type_id=b.customer_activity_type_id
						WHERE 
							customer_activity_type in ('Interacted with Contact Centre','Interacted with Live Chat','Interacted with Member Access',
							'Interacted with REST App','Logged in to REST App','Logged in to REST Advice Platform','Logged in to Member Access' ) 
						GROUP BY
							date_trunc('month',activity_timestamp)
							,member_account_id
		
					)	
								
	   -- Get member wise last month customer activity 
			,step3_get_lastmonth_activity_count
				AS
					(
						SELECT 
							 member_account_id 
							,month_start_activity
							,distinct_activity_month
						FROM 
							step2_get_timeseries_activities
			  			WHERE 
				  			month_start_activity=date_trunc('month',DATEADD(month, -1, CURRENT_DATE))
					)
								
	   -- Get member wise stats for z score 
			,step4_get_statsforzscore
				AS
					(
						SELECT 
							 member_account_id 
							,avg(distinct_activity_month) as average_activity
							,stddev(distinct_activity_month) as stddev_activity
							,count(*) as  count_num_months
						FROM 
							step2_get_timeseries_activities

			  			GROUP by 
			  				member_account_id
					)
			   
	   -- join with last month record 
			,step5_join_lastmonth
				AS
					(
						SELECT 
							 a.member_account_id 
							,average_activity
							,stddev_activity
							,count_num_months
							,month_start_activity
							,distinct_activity_month
						FROM 
							step4_get_statsforzscore as a
						LEFT JOIN
							step3_get_lastmonth_activity_count as b
						ON
							a.member_account_id=b.member_account_id
					)
								
			 -- calculate zscore 
			,step5_zscore
				AS
					(
						SELECT 
							 member_account_id 
							,(distinct_activity_month - average_activity)/stddev_activity as zscore
						FROM 
							step5_join_lastmonth
						WHERE
							count_num_months > 6 
						AND
							stddev_activity >0
					)
								
		--- get the party ID from member_account_id.
		  	,step6_jointoget_party_id
				AS
					(
						SELECT
							party_id
						   ,zscore AS feature_value
						FROM
							 step5_zscore as a   
						LEFT JOIN
							 campaign_ops_v_200.member_account_holder AS mah
						ON
							 a.member_account_id = mah.member_account_id
						AND 
							 primary_party_member_account_indicator = 'true'
						WHERE 
							party_id is not null
					)
		 -- add timestamp and other boiler plate stuff
		   	,last_step_add_feature_id_and_timestamp
				AS
					(
					   SELECT
							  party_id
							  , (SELECT feature_id FROM step0_get_feature_id) AS feature_id
							  , feature_value
							  , getdate() AS feature_timestamp
						FROM
							  step6_jointoget_party_id
					)

				SELECT
					 party_id
					,feature_id
					,feature_value
					,feature_timestamp
				FROM
					last_step_add_feature_id_and_timestamp   
);


CREATE TABLE IF NOT EXISTS staging.feature_customeractivitychange_score_asatdate
(
		  party_id                    VARCHAR(20)
		, feature_id                  BIGINT
		, feature_value               TEXT          ENCODE ZSTD
		, feature_timestamp           TIMESTAMP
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

CREATE OR REPLACE VIEW staging_v_200.feature_customeractivitychange_score_asatdate AS SELECT * FROM staging.feature_customeractivitychange_score_asatdate;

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
		 CAST('feature_customeractivitychange_score_asatdate'  AS varchar(256) ) AS model_refresh_step_name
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
