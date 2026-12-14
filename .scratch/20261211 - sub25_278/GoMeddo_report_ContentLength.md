# Failure report: Exact sync through Named Credential fails with "Content-Length header already present"

**Product:** GoMeddo Subscription Management (namespace `Subscription25`), version 2.78.0.1
**Integration:** Exact Online (NL), Administration field "Exact Authentication Method" = Named Credential
**Environment:** Salesforce sandbox (dev), tested 2026-12-14
**Severity:** blocks all POST/write calls to Exact through a Named Credential (invoice sync); GET calls work

## Summary
With Exact Authentication Method = Named Credential, the package's lookups (GET) succeed, but the invoice insert (POST) fails before the request leaves Salesforce:

    Callout to Exact through Named Credential "nc_FinSysGS_NL" failed: Content-Length header already present Check that the Named Credential exists, that its External Credential is authenticated, that the running user has access to its principal, and that Subscription25 is an allowed namespace.

The same invoice syncs successfully when the Administration is set to the default (previous) authentication method. The trailing hint text is generic and misleading: the named credential, authentication, permission and namespace are all correct (see "What we ruled out").

## Expected vs actual
- Expected: invoice goes from SCHEDULED to COMPLETE in Exact through the named credential.
- Actual: `Int_Exact_Action.InsertInvoices` logs the error above, the invoice stays SCHEDULED/PENDING and is retried with the same error on every run.

## Evidence (Subscription25__Administration_Log__c, 2026-12-14 UTC)
Run 12:48:06 (Named Credential):
- Int_Exact_Action.LookupByCode: Success (x2)
- Int_Exact_Action.RestCall: Success
- Int_Exact_Action.InsertInvoices: **Error** (message above)

Run 13:12:29 (Administration switched to Default authentication, same invoice I-2612-00443893):
- LookupByCode x2, RestCall, InsertInvoices: all **Success**; invoice COMPLETE, Exact order number set.

Job chain: Job_Synchronisation (BatchApex) -> Job_ExactQueue (BatchApex + worker) -> Int_Exact_Action.InsertInvoices. AsyncApexJob shows 0 errors for the jobs themselves; the failure is only in the Administration log.

## Root cause (our analysis, package code not visible to us)
Salesforce adds `Content-Length` itself on callouts to a Named Credential and rejects a request when Apex also sets that header. We reproduced the exact exception with plain Apex against the same credential:

    HttpRequest r = new HttpRequest();
    r.setEndpoint('callout:nc_FinSysGS_NL/api/v1/current/Me');
    r.setMethod('POST');
    r.setBody('{}');
    r.setHeader('Content-Type', 'application/json');
    r.setHeader('Content-Length', '2');   // <- remove this line and the callout is sent
    new Http().send(r);

- With the `Content-Length` header set: `System.CalloutException: Content-Length header already present`
- Without it: request reaches Exact (HTTP 403 for this endpoint, i.e. the credential works)

GET requests have no body and therefore no manually set Content-Length, which is why the lookups work. We therefore suspect the package sets `Content-Length` on requests with a body (the Insert Invoices POST). Please check the HTTP request builder used when the authentication method is Named Credential; the header must not be set in that path.

## Precedent in our own code
Our own Apex had the same problem when we moved our Exact calls to Named Credentials. The fix was to delete the single line that sets `Content-Length` and only call `setBody(...)`:

    if (!String.isBlank(content)) {
        // removed: request.setHeader('Content-Length', String.valueOf(content.length()));
        request.setBody(content);
    }

After that, POST/PATCH calls through the Named Credential work. The package most likely needs the same one-line change in its request builder.

## What we ruled out
- Named credential exists and is enabled (`nc_FinSysGS_NL`, SecuredEndpoint, generate authorization header = true).
- External credential principal authenticated: GET lookups return HTTP 200 with the same credential (account lookup by debtor code returns the expected Exact account).
- Running user has the principal through a permission set.
- Allowed namespace: parameter AllowedManagedPackageNamespaces = Subscription25 is set. Before it was set the error was "The callout couldn't access the endpoint"; after it, the error became Content-Length.
- Not a data problem: the failure occurs for every invoice, and the same invoice succeeds with Default authentication.

## Reproduction steps
1. Install 2.78.0.1; create an Exact Named Credential + External Credential (OAuth) with the principal authenticated and the namespace Subscription25 allowed.
2. Administration (Exact): Named Credential = the credential, Exact Authentication Method = Named Credential.
3. Have an invoice with Sync State SCHEDULED (or RESCHEDULE) for that Administration.
4. Run Job_Synchronisation (it starts Job_ExactQueue).
5. Open Subscription25__Administration_Log__c: Int_Exact_Action.InsertInvoices = Error with the message above.

## Request
1. A package fix that does not set `Content-Length` on callouts made through a Named Credential (and a release/patch version for 2.78).
2. Confirmation whether other POST/PATCH actions (account/contact/order sync, Int_Exact_Action.*) are affected the same way.
3. Until then, confirmation that the Default authentication method remains supported for Exact.
4. Optional: replace the generic hint text in the error with the underlying exception.
