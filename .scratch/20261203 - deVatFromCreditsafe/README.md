# German VAT import from Creditsafe sheet (2026-12-03, prod)

Source: `2026112025 - creditsafe_batch_MiDE customer - VAT IDs.xlsx` (tabs TrackPilot + security; ZUGFeRD tab has debtor numbers only).
Columns used: Customer Reference (Account Id), UST ID. Registration Number was empty everywhere, so CoC_Number__c was not touched.

## VAT_Number__c
- Rules: n/a skipped; spaces stripped; only fill where prod was empty; German check digit + VIES checked.
- 179 VIES-valid accounts filled (bulk job 750Tx00000idbCtIAI); 175 flagged SyncToFinancialSystem__c (FinancialIdAccount__c filled + active subscriptions).
- 9 VIES-invalid numbers filled on user instruction and flagged for Exact: Hausmann first (record update), then the other 8 (job 750Tx00000idrO5IAI).
- Not filled: 2 failing check digit (Clean Team Potsdam DE824196035, Z Sportwagenvermietung DE111709529), Strabag Rail conflict (sheet DE811854556 vs prod DE250263495), August Dahm (no Account Id).
- Backup: prod_backup_before_vat.csv (old VAT empty + old sync flag).

## Invoices (Germany, Draft, invoice date 2026-12-01, 862 total, all B2B)
- Flagged Subscription25__Status__c = FINALIZED: first 10 (5 with VAT, 5 without; job 750Tx00000idrSvIAI), 50 (batch1, job 750Tx00000ie1thIAA), 40 by a waiting loop, then the rest in batches of 20 (invoice_batches_20/).
- Finalize + Exact order sync then ran automatically; all 862 finalized in Exact by 16:14 UTC.
