// Copies marketing bounces (Data Cloud, see Svc_MarketingBounce) to the Contact: Marketing_Bounce_Type__c / _Date__c / _Address__c.
// Looks back LOOKBACK_DAYS (3) so a missed day is caught; the run is idempotent. In finish, contacts whose email address was changed
// since the bounce are cleared (the address is fixed). Segments exclude a contact while Marketing_Bounce_Date__c is filled.
// Runs daily as a step of the Day job dispatcher (JobDispatcherStep Day_MarketingBounceSync).
// Needs a Subscription25__Schedulable_Class__c record (Name + Unique_Name__c = class name).
// Manual run:  Database.executeBatch(new Batch_MarketingBounceSync(), 100);
// Batch size <= 100: the "rab - Contact" flow faults on a multi-row update of Contacts with a blank Email_Encrypted__c / Unique_Key__c,
// those are updated one at a time (like Batch_RotatePreferenceTokens).
global class Batch_MarketingBounceSync extends Subscription25.Job_AbstractBatch2 implements Database.Stateful, Util_JobDispatcher.Step {

	private static final AccessLevel RUNNING_MODE = AccessLevel.SYSTEM_MODE;

	private Map<Id, Svc_MarketingBounce.Bounce> bounces = new Map<Id, Svc_MarketingBounce.Bounce>();
	private Integer flagged = 0;
	private Integer cleared = 0;
	private Integer failed = 0;
	private List<String> errors = new List<String>();

	private String dispatcher;

	public void setDispatcher(String dispatcher) {
		this.dispatcher = dispatcher;
	}

	global Batch_MarketingBounceSync() {
		super('Batch_MarketingBounceSync');
	}

	public override Integer getBatchSize() {
		return 100;
	}

	public override Database.QueryLocator startBatch(Database.BatchableContext bc) {
		bounces = Svc_MarketingBounce.fetchBounces(Datetime.now().addDays(-Svc_MarketingBounce.LOOKBACK_DAYS));
		Set<Id> ids = bounces.keySet();
		return Database.getQueryLocatorWithBinds(
			'SELECT Id, Email, Marketing_Bounce_Type__c, Marketing_Bounce_Address__c, Email_Encrypted__c, Unique_Key__c FROM Contact WHERE Id IN :ids',
			new Map<String, Object>{ 'ids' => ids }, RUNNING_MODE);
	}

	public override void executeBatch(Database.BatchableContext bc, List<SObject> scope) {
		List<Contact> bulkRows = new List<Contact>();
		List<Contact> singly = new List<Contact>();
		for (Contact c : (List<Contact>) scope) {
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
		// clear the bounces of contacts whose address was fixed
		for (Contact c : [SELECT Id, Email, Marketing_Bounce_Address__c, Email_Encrypted__c, Unique_Key__c FROM Contact
				WHERE Marketing_Bounce_Date__c != null WITH SYSTEM_MODE LIMIT 2000]) {
			if (String.isNotBlank(c.Email) && String.isNotBlank(c.Marketing_Bounce_Address__c)
				&& c.Email.toLowerCase() == c.Marketing_Bounce_Address__c.toLowerCase()) {
				continue;
			}
			save(new List<Contact>{ new Contact(Id = c.Id, Marketing_Bounce_Type__c = null, Marketing_Bounce_Date__c = null, Marketing_Bounce_Address__c = null) }, false);
		}
		System.debug(LoggingLevel.INFO, 'Batch_MarketingBounceSync: flagged ' + flagged + ', cleared ' + cleared + ', failed ' + failed + ' ' + errors);
		Util_JobDispatcher.startNext(this.dispatcher, 'Batch_MarketingBounceSync');
	}
}
