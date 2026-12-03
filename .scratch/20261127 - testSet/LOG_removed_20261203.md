# Test set removal 2026-12-03 (dev and acc)
Removed with `03_cleanup.apex` (PATTERN `TESTSET %`). Recreate with `01_base.apex` + `02_contract.apex` (README).

| Org | Accounts | Invoices (number) |
|---|---|---|
| dev | TESTSET A B.V. `001bd00000vBNlLAAW`, TESTSET B B.V. `001bd00000vBNlMAAW` | I-2611-00443883 (NL26900001, 530.00, A), I-2611-00443884 (NL26900002, 72.40, B), I-2611-00443885 (NL26900003, 52.40, B) |
| acc | TESTSET A B.V. `001G500001XiKqkIAF`, TESTSET B B.V. `001G500001XiKqlIAF` | I-2611-00570508 (NL26900001), I-2611-00570509 (NL26900002), I-2611-00570510 (NL26900003), I-2612-00571971 (no number, 52.40, B, created by the acc December run) |

State when logged: numbered invoices WILL_NOT_BE_SENT, `CII_Merge_Status__c` SUCCESS, Mustang valid after the BR-23 unit fix. The cost-type fallback is gone (e4df53c), re-tested in dev and acc with Test_Svc_CIIInvoiceXmlBuilder (11/11).

**Done 2026-12-03:** removed in dev and acc (TS_RESULT=CLEANED, 0 accounts, 0 contacts, 0 invoices left). The cleanup script needed three fixes: clear the account contact lookups and Digital_Invoicing first (validation), delete the cases linked to the test contacts, and no semi-join with OR.
