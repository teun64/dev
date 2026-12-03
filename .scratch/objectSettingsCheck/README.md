# Partial object deploy = risk (rule since 2026-12-03)
A deploy that contains only part of a CustomObject (searchLayouts, actionOverrides, list views, a few fields...) resets the object's top-level settings to the defaults of the file: Track Activities, Allow in Chatter Groups, Allow Reports, History, Search, Sharing, Bulk/Streaming API, Feeds.
Incident: 2026-12-02 14:28 UTC the "Release finalize" mdapi deploy (searchLayouts only) switched Track Activities off on Invoice in acc and prod; package invoice mails failed with "Invalid entity type for whatId" (~1,380 invoices) until it was switched back on 2026-12-03.

Process for every deploy that touches a CustomObject, in every org, prod included:
1. `objsettings.sh snap <org> <Object__c> before`
2. deploy
3. `objsettings.sh snap <org> <Object__c> after`, then `objsettings.sh diff <org> <Object__c>`
4. any difference that was not intended: set it back (Setup > Object Manager > object > Details > Edit; Track Activities = "Allow Activities"), snap again, diff again. Also check SetupAuditTrail for changedCustEntActivityOff and similar entries.
Prefer deploying the full object file or only fields/webLinks/layouts as separate components over a partial object file.
