trigger Business_Entities_c on Business_Entities__c (after insert, after update) {
    Svc_ElectronicInvoiceFormat.syncToAdministrations(Trigger.new, Trigger.isUpdate ? Trigger.oldMap : null);
}
