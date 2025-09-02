/*
		FEATURE - count_ALL_advisorcontactrest_count_asatdate
		DEV : Deepesh Sharma
		JIRA :https://restsuper.atlassian.net/browse/DAPRS-1211
		The count of how many times adviser contacts Rest through the Call centre is a potential trigger for the member to roll-out. Possible use in attrition modelling and outbound call from our Advice team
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
	  'count_all_advisorcontactrest_count_asatdate'
	, 'The count indicates how many times advisor contacted REST for a particular member'
	, 'INTEGER'
	, null
	, 'Customer Analytics'
	, TRUE
	, TRUE
	, '2019-10-24'
)
;

SET timezone TO 'Australia/Sydney';

CREATE OR REPLACE VIEW staging_v.feature_count_all_advisorcontactrest_count_asatdate AS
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
            					feature_name = 'count_all_advisorcontactrest_count_asatdate'
            		)
          -- Get all advisor contacts for a member, group them
            ,step1_get_count_advisor
                AS
                    (   
                        SELECT     
                             member_account_id
                            ,count(distinct(activity_timestamp)) AS feature_value
                            
                        FROM
                             customer_activity_store_v_200.customer_activity             AS ca
                        LEFT JOIN
                             customer_activity_store_v_200.customer_activity_type  AS ty
                        ON
                             ca.customer_activity_type_id = ty.customer_activity_type_id 
                        WHERE
                             customer_activity_type = 'Advisor contacted REST' 
                        GROUP BY 
                            member_account_id
                    )
                            
               --- get the party ID from member_account_id.
            ,step1_jointoget_party_id
                AS
                    (
                        SELECT
                            party_id
                            ,feature_value
                        FROM
                          step1_get_count_advisor AS step1
                        LEFT JOIN
                          campaign_ops_v_200.member_account_holder AS mah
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
                            ,(SELECT feature_id FROM step0_get_feature_id) AS feature_id
                            ,feature_value
                            ,getdate() AS feature_timestamp
                        FROM
                            step1_jointoget_party_id
                    )

                SELECT
                     party_id
                    ,feature_id
                    ,feature_value
                    ,feature_timestamp
                FROM
                    last_step_add_feature_id_and_timestamp   

);

CREATE TABLE IF NOT EXISTS staging.feature_count_all_advisorcontactrest_count_asatdate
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

CREATE OR REPLACE VIEW staging_v_200.feature_count_all_advisorcontactrest_count_asatdate AS SELECT * FROM staging.feature_count_all_advisorcontactrest_count_asatdate;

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
         CAST('feature_count_all_advisorcontactrest_count_asatdate'  AS varchar(256) ) AS model_refresh_step_name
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



