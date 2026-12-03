// Processes the bounced Salesforce mails (invoice mails, mails from a Case) that trigger EmailMessage flagged with Email_Error_Pending__c:
// stamps the contact (Email_Error_Source__c Invoice or Service, address, reference, invoice / case) and sets the flag back to false (Svc_EmailBounce.process).
// Marketing Cloud bounces come from Batch_MarketingBounceSync. Runs daily as a step of the Day job dispatcher (JobDispatcherStep Day_EmailBounceSync).
// Needs a Subscription25__Schedulable_Class__c record (Name + Unique_Name__c = class name).
// Manual run:  Database.executeBatch(new Batch_EmailBounceSync(), 20);
// Batch size 20 (each contact: stamp + follow-up case, SOQL/DML limits): every contact is updated on its own (the "rab - Contact" flow faults on multi-row updates with a blank Email_Encrypted__c / Unique_Key__c).
global class Batch_EmailBounceSync extends Subscription25.Job_AbstractBatch2 implements Util_JobDispatcher.Step {

	private String dispatcher;

	public void setDispatcher(String dispatcher) {
		this.dispatcher = dispatcher;
	}

	global Batch_EmailBounceSync() {
		super('Batch_EmailBounceSync');
	}

	public override Integer getBatchSize() {
		return 20;
	}

	public override Database.QueryLocator startBatch(Database.BatchableContext bc) {
		return Database.getQueryLocator([SELECT Id, RelatedToId, ToAddress FROM EmailMessage WHERE Email_Error_Pending__c = true WITH SYSTEM_MODE ORDER BY CreatedDate, Id]);
	}

	public override void executeBatch(Database.BatchableContext bc, List<SObject> scope) {
		Svc_EmailBounce.process((List<EmailMessage>) scope);
	}

	public override void finishBatch(Database.BatchableContext bc) {
		Util_JobDispatcher.startNext(this.dispatcher, 'Batch_EmailBounceSync');
	}
}
