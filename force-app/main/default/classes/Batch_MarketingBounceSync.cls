// Copies marketing bounces (Data Cloud, see Svc_MarketingBounce) to the Contact: Email_Error_Source__c (Marketing) / _Type__c / _Date__c / _Address__c / _Reference__c / _Campaign__c.
// Looks back LOOKBACK_DAYS (3) so a missed day is caught; the run is idempotent. In finish, contacts whose email address was changed
// since the bounce are cleared (the address is fixed). Segments exclude a contact while Email_Error_Date__c is filled (any source). An error of another source (Invoice, Service) on the same address keeps its source.
// Runs daily as a step of the Day job dispatcher (JobDispatcherStep Day_MarketingBounceSync).
// Needs a Subscription25__Schedulable_Class__c record (Name + Unique_Name__c = class name).
// Two stages: the Subscription25 framework writes the job record before start, and Salesforce refuses the Data Cloud query while work is uncommitted
// (ExternalObjectException). Stage 1 (no preloaded bounces) fetches in execute, its finish starts stage 2 with the bounces; stage 2 processes the contacts.
// Manual run:  Database.executeBatch(new Batch_MarketingBounceSync(), 100);
// Batch size <= 100: the "rab - Contact" flow faults on a multi-row update of Contacts with a blank Email_Encrypted__c / Unique_Key__c,
// those are updated one at a time (like Batch_RotatePreferenceTokens).
global class Batch_MarketingBounceSync extends Subscription25.Job_AbstractBatch2 implements Database.Stateful, Database.AllowsCallouts, Util_JobDispatcher.Step {

	private static final AccessLevel RUNNING_MODE = AccessLevel.SYSTEM_MODE;

	private Map<Id, Svc_MarketingBounce.Bounce> bounces = new Map<Id, Svc_MarketingBounce.Bounce>();
	private Integer flagged = 0;
	private Integer cleared = 0;
	private Integer failed = 0;
	private List<String> errors = new List<String>();

	private String dispatcher;
	private Integer lookbackDays = Svc_MarketingBounce.LOOKBACK_DAYS;
	private Integer fallout = 0;
	private Boolean preloaded = false;

	public void setDispatcher(String dispatcher) {
		this.dispatcher = dispatcher;
	}

	global Batch_MarketingBounceSync() {
		super('Batch_MarketingBounceSync');
	}

	// stage 2: the bounces are already fetched
	@TestVisible private Batch_MarketingBounceSync(Map<Id, Svc_MarketingBounce.Bounce> loaded, String dispatcher) {
		this();
		this.bounces = loaded;
		this.dispatcher = dispatcher;
		this.preloaded = true;
	}

	// manual backfill: new Batch_MarketingBounceSync(45) looks back 45 days instead of 3
	global Batch_MarketingBounceSync(Integer lookbackDays) {
		this();
		this.lookbackDays = lookbackDays;
	}

	public override Integer getBatchSize() {
		return 100;
	}

	public override Database.QueryLocator startBatch(Database.BatchableContext bc) {
		if (!preloaded) {
			// stage 1: one dummy row, the fetch happens in execute
			return Database.getQueryLocatorWithBinds('SELECT Id FROM User WHERE Id = :uid', new Map<String, Object>{ 'uid' => UserInfo.getUserId() }, RUNNING_MODE);
		}
		Set<Id> ids = bounces.keySet();
		return Database.getQueryLocatorWithBinds(
			'SELECT Id, Email, Email_Error_Source__c, Email_Error_Type__c, Email_Error_Address__c, Email_Encrypted__c, Unique_Key__c FROM Contact WHERE Id IN :ids',
			new Map<String, Object>{ 'ids' => ids }, RUNNING_MODE);
	}

	public override void executeBatch(Database.BatchableContext bc, List<SObject> scope) {
		if (!preloaded) {
			bounces = Svc_MarketingBounce.fetchBounces(Datetime.now().addDays(-lookbackDays));
			return;
		}
		List<Contact> bulkRows = new List<Contact>();
		List<Contact> singly = new List<Contact>();
		List<Svc_MarketingBounce.Bounce> toCollect = new List<Svc_MarketingBounce.Bounce>();
		for (Contact c : (List<Contact>) scope) {
			// fallout: every bounce whose address is still the current address of the contact
			for (Svc_MarketingBounce.Bounce b : bounces.get(c.Id).all) {
				if (String.isNotBlank(c.Email) && String.isNotBlank(b.address) && c.Email.toLowerCase() == b.address.toLowerCase()) {
					toCollect.add(b);
				}
			}
			Contact upd = Svc_MarketingBounce.apply(c, bounces.get(c.Id));
			if (upd == null) {
				continue;
			}
			if (String.isBlank(c.Email_Encrypted__c) || String.isBlank(c.Unique_Key__c)) {
				singly.add(upd);
			} else {
				bulkRows.add(upd);
			}
		}
		save(bulkRows, true);
		for (Contact upd : singly) {
			save(new List<Contact>{ upd }, true);
		}
		fallout += Svc_CampaignFallout.collect(toCollect);
		Svc_CampaignFallout.fallbackFailed(toCollect);
	}

	private void save(List<Contact> toUpdate, Boolean flag) {
		if (toUpdate.isEmpty()) {
			return;
		}
		List<Database.SaveResult> results = Database.update(toUpdate, false, RUNNING_MODE);
		for (Integer i = 0; i < results.size(); i++) {
			if (results[i].isSuccess()) {
				if (flag) { flagged++; } else { cleared++; }
				continue;
			}
			failed++;
			if (errors.size() < 100) {
				errors.add(toUpdate[i].Id + ': ' + results[i].getErrors()[0].getMessage());
			}
		}
	}

	public override void finishBatch(Database.BatchableContext bc) {
		if (!preloaded && !bounces.isEmpty()) {
			Database.executeBatch(new Batch_MarketingBounceSync(bounces, dispatcher), getBatchSize());
			return;
		}
		// clear the bounces of contacts whose address was fixed; their open follow-up case is closed
		Set<Id> clearedIds = new Set<Id>();
		for (Contact c : [SELECT Id, Email, Email_Error_Address__c, Email_Encrypted__c, Unique_Key__c FROM Contact
				WHERE Email_Error_Date__c != null WITH SYSTEM_MODE LIMIT 100]) {
			if (String.isNotBlank(c.Email) && String.isNotBlank(c.Email_Error_Address__c)
				&& c.Email.toLowerCase() == c.Email_Error_Address__c.toLowerCase()) {
				continue;
			}
			clearedIds.add(c.Id);
			save(new List<Contact>{ new Contact(Id = c.Id, Email_Error_Source__c = null, Email_Error_Type__c = null, Email_Error_Date__c = null, Email_Error_Address__c = null, Email_Error_Reference__c = null, Email_Error_Campaign__c = null, Email_Error_Invoice__c = null, Email_Error_Case__c = null) }, false);
		}
		Svc_EmailErrorCase.closeFor(clearedIds);
		System.debug(LoggingLevel.INFO, 'Batch_MarketingBounceSync: flagged ' + flagged + ', fallout ' + fallout + ', cleared ' + cleared + ', failed ' + failed + ' ' + errors);
		Util_JobDispatcher.startNext(this.dispatcher, 'Batch_MarketingBounceSync');
	}
}
