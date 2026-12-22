/**
 * 20261215 TRi Imports the financial system activities (Gespreksnotities) into the account feed
 * (Util_FinancialSystemActivity). Day step of the job dispatcher (JobDispatcherStep Day_FinancialSystemActivitySync): one run
 * per administration of RESELLERS, read only (READ credential), at most Util_FinancialSystemActivity.MAX_PAGES pages; the
 * rest follows on the next Day run (the start date is the newest note in the feed).
 * Scheduled as a Subscription25 job (Subscription25__Schedulable_Class__c, Name = Unique Name = class name).
 *
 * Manual run / backfill (chains itself while there is more, oldest first):
 *   dry run, nothing written:  Database.executeBatch(new Batch_FinancialSystemActivitySync(System.now().addDays(-90), true, 40, adminId, null), 1);
 *   real run:                   Database.executeBatch(new Batch_FinancialSystemActivitySync(System.now().addDays(-90), false, 40, adminId, null), 1);
 * adminId is required for a manual run; the last parameter limits the run to the given account GUIDs (tests), or null.
 */
global class Batch_FinancialSystemActivitySync extends Subscription25.Job_AbstractBatch2 implements Database.AllowsCallouts, Database.Stateful, Util_JobDispatcher.Step {
	public static final String CLASS_NAME = 'Batch_FinancialSystemActivitySync';
	// reseller codes that run in the Day step: Netherlands only. DE ('5') and UK ('6') are ready for manual runs (adminId); add them
	// here after the prod dry run, backfill and check of each country.
	public static final Set<String> RESELLERS = new Set<String>{ '1' };

	private String dispatcher;
	private Datetime since;
	private Boolean dryRun = false;
	private Integer maxPages;
	private Id adminId;
	private Set<String> onlyAccountGuids;
	// manual run: where the next run continues
	private Datetime continueFrom;

	public void setDispatcher(String dispatcher) {
		this.dispatcher = dispatcher;
	}

	global Batch_FinancialSystemActivitySync() {
		super(CLASS_NAME);
	}

	global Batch_FinancialSystemActivitySync(Datetime since, Boolean dryRun, Integer maxPages, Id adminId, Set<String> onlyAccountGuids) {
		super(CLASS_NAME);
		this.since = since;
		this.dryRun = dryRun == true;
		this.maxPages = maxPages;
		this.adminId = adminId;
		this.onlyAccountGuids = onlyAccountGuids;
	}

	public override Integer getBatchSize() {
		return 1;
	}

	public override Database.QueryLocator startBatch(Database.BatchableContext bc) {
		// no bind variables: the Subscription25 job framework runs the locator outside this method's scope
		String q = 'SELECT Id, Name, Reseller__c, Subscription25__Active__c, Subscription25__Synchronisation__c, Subscription25__Named_Credential__c,'
			+ ' Subscription25__Twinfield_Company_Code__c, Acceptance_Environment_Available__c,'
			+ ' Daily_Limit__c, FinancialRateLimitMaxPercentage__c, FinancialRateLimitRemaining__c, FinancialRateLimitResetOn__c'
			+ ' FROM Subscription25__Administration__c WHERE Subscription25__Active__c = true AND Subscription25__Synchronisation__c = \''
			+ Util_FinancialSystem.SYNC_EXACT + '\'';
		if (this.adminId != null) {
			q += ' AND Id = \'' + this.adminId + '\'';
		} else {
			List<String> codes = new List<String>();
			for (String c : RESELLERS) {
				codes.add('\'' + String.escapeSingleQuotes(c) + '\'');
			}
			q += ' AND Reseller__c IN (' + String.join(codes, ',') + ')';
		}
		return Database.getQueryLocator(q + ' ORDER BY Reseller__c', AccessLevel.SYSTEM_MODE);
	}

	public override void executeBatch(Database.BatchableContext bc, List<SObject> scope) {
		for (SObject so : scope) {
			Batch_FinancialSystemActivitySync.importAdministration((Subscription25__Administration__c) so, this);
		}
	}

	private static void importAdministration(Subscription25__Administration__c admin, Batch_FinancialSystemActivitySync job) {
		if (!Util_FinancialSystem.isSyncEnabled(admin, Util_FinancialSystem.CredentialPurpose.READ)) {
			return;
		}
		Event_Log__c log = Util_Event.getLog(null, 'S', 'E', 'FeedItem', 'importActivities', admin.Id, admin.Name, null);
		try {
			Util_FinancialSystemActivity.Result res = Util_FinancialSystemActivity.run(
				admin, job.since, job.dryRun, job.maxPages, job.onlyAccountGuids, log.GUID__c);
			log.Message__c = (job.dryRun ? 'DRY RUN (nothing posted)\n' : '') + res.toString()
				+ (res.unmatchedAccounts.isEmpty() ? '' : '\nUnmatched accounts: ' + String.join(new List<String>(res.unmatchedAccounts), '; '))
				+ (res.unmatchedUsers.isEmpty() ? '' : '\nUnmatched creators: ' + String.join(new List<String>(res.unmatchedUsers), '; '))
				+ (res.saveErrors.isEmpty() ? '' : '\nSave errors: ' + String.join(res.saveErrors, '; '));
			if (res.errors > 0) {
				log.Result_Status__c = Util_Event.LogResultStatus.ERROR.name();
			}
			if (job.since != null && res.hasMore && res.lastCreated != null) {
				job.continueFrom = res.lastCreated;
			}
		} catch (Exception e) {
			// rate limit, no capacity, credential problems: logged; the next run continues from the newest note
			log.Result_Status__c = Util_Event.LogResultStatus.ERROR.name();
			log.Message__c = e.getMessage() + '\n' + e.getStackTraceString();
		}
		Util_FinancialSystem.saveLimits();
		Util_FinancialSystem.saveLogs(new List<Event_Log__c>{ log }, new Set<String>{ Util_FinancialSystem.namedCredential(admin, Util_FinancialSystem.CredentialPurpose.READ) }, null);
	}

	public override void finishBatch(Database.BatchableContext bc) {
		if (this.continueFrom != null && this.adminId != null) {
			Database.executeBatch(new Batch_FinancialSystemActivitySync(this.continueFrom, this.dryRun, this.maxPages, this.adminId, this.onlyAccountGuids), 1);
			return;
		}
		Util_JobDispatcher.startNext(this.dispatcher, CLASS_NAME);
	}
}
