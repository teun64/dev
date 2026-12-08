// Additive FLS: every parent (profile / permission set) that has access to an OLD field gets the same access (read/edit) on the NEW field.
// Direct DML on FieldPermissions is additive, unlike a whole PermissionSet deploy (see memory reference_permissionset_platform_gotchas).
// Run per org with: sf apex run -o <org> -f fls_grant.apex   (re-runnable: skips rows that exist)
Map<String, String> pairs = new Map<String, String>{
    'Account.Cost_Center_invoicing__c' => 'Account.Buyer_Reference__c',
    'Account.Invoice_Payment_Remark__c' => 'Account.Buyer_Reference_Remark__c',
    'Subscription25__Invoice__c.Cost_Center_invoicing__c' => 'Subscription25__Invoice__c.Buyer_Reference__c',
    'Subscription25__Invoice__c.Payment_Remark__c' => 'Subscription25__Invoice__c.Buyer_Reference_Remark__c'
};
Set<String> newFields = new Set<String>(pairs.values());
Set<String> existing = new Set<String>();
for (FieldPermissions fp : [SELECT ParentId, Field FROM FieldPermissions WHERE Field IN :newFields]) existing.add(fp.ParentId + '|' + fp.Field);
List<FieldPermissions> toInsert = new List<FieldPermissions>();
for (FieldPermissions o : [SELECT ParentId, SobjectType, Field, PermissionsRead, PermissionsEdit FROM FieldPermissions WHERE Field IN :pairs.keySet()]) {
    String nf = pairs.get(o.Field);
    if (existing.contains(o.ParentId + '|' + nf)) continue;
    toInsert.add(new FieldPermissions(ParentId = o.ParentId, SobjectType = o.SobjectType, Field = nf, PermissionsRead = o.PermissionsRead, PermissionsEdit = o.PermissionsEdit));
}
System.debug('FLS_TO_INSERT=' + toInsert.size());
Integer ok = 0; Integer failed = 0; List<String> errs = new List<String>();
for (Database.SaveResult r : Database.insert(toInsert, false)) {
    if (r.isSuccess()) ok++; else { failed++; if (errs.size() < 5) errs.add(r.getErrors()[0].getMessage()); }
}
System.debug('FLS_OK=' + ok + ' FLS_FAILED=' + failed + ' ' + errs);
