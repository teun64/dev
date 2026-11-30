SELECT
  c.ssot__Id__c                      AS contract_id,
  c.ssot__ContractNumber__c          AS contract_number,
  c.Account_ID__c                    AS account_id,
  CASE WHEN acc.IsBusiness__c = true THEN 'B2B' ELSE 'B2C' END AS audience,
  a.Reseller_c__c                    AS reseller,
  be.Business_Name_c__c              AS entity_name,
  c.Status__c                        AS contract_status,
  c.System_Platform__c               AS platform,
  c.Base_Product_Reporting__c        AS product_group,
  cp.Subscription25_Price_c__c       AS price_old,
  CASE WHEN d.Id__c IS NULL THEN 'none' WHEN d.isFixedPrice__c = true THEN 'fixed' ELSE 'discount' END AS agreement,
  0.50 * (1 - COALESCE(d.From_Discount_1__c, 0) / 100)   AS increase,
  cp.Subscription25_Price_c__c + 0.50 * (1 - COALESCE(d.From_Discount_1__c, 0) / 100) AS price_new,
  v.Subscription25_VAT_Percentage_c__c AS vat_pct,
  CASE WHEN 0.50 * (1 - COALESCE(d.From_Discount_1__c, 0) / 100) / cp.Subscription25_Price_c__c > 0.10 THEN 1 ELSE 0 END AS show_dissolution
FROM ssot__Contract__dlm c
JOIN Administration__dlm a   ON c.Administration__c = a.Id__c
JOIN Business_Entities__dlm be ON a.Business_Entity_c__c = be.Id__c
JOIN VATRate__dlm v          ON a.VAT_Rate_Default_c__c = v.Id__c
JOIN Contract_Product__dlm cp ON cp.Subscription25_Contract_c__c = c.ssot__Id__c
JOIN ssot__Product__dlm p    ON cp.Subscription25_Product_c__c = p.ssot__Id__c AND p.Base_Service__c = true
JOIN ssot__Account__dlm acc  ON acc.ssot__Id__c = c.Account_ID__c
LEFT JOIN Product_Discount_Home__dlm d
  ON c.ProductDiscountKey__c = CONCAT(SUBSTR(d.Account__c, 1, 15), SUBSTR(d.Product__c, 1, 15))
 AND d.PriceAgreementType__c = 'Subscriptions' AND d.IsActive__c = true AND d.Status__c = 'Activated'
WHERE c.Status__c IN ('Activated', 'Closed')
  AND a.Reseller_c__c = '1'
  AND c.Base_Product_Reporting__c IN ('MiBlack','MiBlack-R','MiBlue','MiGreen','MiGrey','MiOrange','MiOrange-R','MiRoyal Blue','MiWhite','MiYellow','All-in-one','Live volgen','Rapportage Fiscaal','Rapportages uitgebreid','Tachograaf Only download service')
  AND cp.Subscription25_Price_c__c > 0
  AND COALESCE(d.isFixedPrice__c, false) = false
