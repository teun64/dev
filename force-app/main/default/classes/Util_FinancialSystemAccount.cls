/**
 * Account sync to the financial system (Exact Online), bulkified. Successor of Util_Exact.syncAccount.
 *
 * syncAccounts() handles many accounts in one transaction: all callouts first, then one DML phase
 * (Accounts, AccountContactRelations, logs, rate limits). Per account, per part:
 *  - account     : POST (new) / PUT (changed); duplicate-prevention match GET only for unchecked accounts,
 *                  never links an Exact account that another Salesforce account already uses
 *  - account     : POST (new, with the establishment address once) / PUT (changed, never with an address); duplicate-
 *                  prevention match GET only for unchecked accounts, never links an Exact account that another Salesforce
 *                  account already uses
 *  - contacts    : main / invoice / shipping contact, one Exact contact per AccountContactRelation
 *                  (ACR.FinancialIdContact__c); Exact account MainContact = the INVOICE contact (fallback: Main-role
 *                  contact), set after the contacts and again after every account PUT. Any other relation with an Exact
 *                  id that is flagged (changed contact) is maintained as well.
 *  - addresses   : each the Main address of its type, linked to the contact of its role. Visit (type 1, always, the
 *                  establishment address, id in FinancialIdVisitingAddress__c) + main contact; invoice (type 3) = invoice
 *                  address when used (useInvoiceAddress__c), otherwise the establishment address, + main contact; delivery
 *                  (type 4) likewise (useShippingAddress__c) + shipping contact. Invoice / delivery are created only when
 *                  the address or contact differs from the establishment address + main contact. An Exact address that
 *                  exists is never deleted: when not needed it is kept up to date as the establishment address + its role
 *                  contact. A stale id (403 / 404) is dropped and the Main address of the type looked up again.
 *  - names       : the Main-role contact with the same name as the Exact main (invoice) contact but another email address
 *                  gets " (m)" after its last name in Exact, a shipping contact " (s)" (same name as the main or the
 *                  Main-role contact); the Exact main contact is never renamed. Removed again when the clash is gone.
 *  - bank/mandate: an Exact bank account number cannot be changed, so a changed IBAN means GET (exists?) or POST;
 *                  an existing, not cancelled mandate of the bank account is reused before a new one is created
 *                  (first sync); after a real change of IBAN / holder name the old mandate is deleted (else
 *                  cancelled), the old bank account deleted when Exact allows it, and a new mandate created
 * A relation without an Exact contact id is first matched against the Exact account's contacts (email, then name)
 * before a new Exact contact is created (no duplicates on the first sync of an existing account); a stored id that no
 * longer exists in Exact (403 / 404 and not among the account's Exact contacts) is dropped and matched again.
 * A sync without a hard failure (soft warnings allowed) clears FinancialSyncForce__c (go-live marker: push before the next
 * order / invoice); a fully successful one stamps FinancialSystemLastSyncDate__c on the account. Every relation whose
 * contact was sent gets FinancialSystemLastSyncDate__c.
 * Only parts whose fingerprint (FinancialSyncState__c) changed are sent. Exact ids live on the Account
 * (FinancialId*__c) and the ACR, not on Subscription25__Debtor_Number__c.
 * Failed accounts keep SyncToFinancialSystem__c and are retried with exponential back-off.
 *
 * syncFlaggedContacts() (Batch_FinancialSystemContactSync) handles changed contacts without an account sync: a
 * flagged relation with an Exact id is PUT directly; one without an Exact id but with a Main / Invoice / Shipping
 * role flags its account (the account sync creates the contact and links it to the address), as does the main /
 * invoice / shipping contact of an account with more than one of them (a name change can add or remove a suffix).
 * A relation with an Exact contact but no role left (and not the account's main / invoice / shipping contact) is
 * retired in Exact: last name + " (DO NOT USE)", email cleared, excluded from mailings, EndDate = today (inactive).
 * When it gets a role again, the contact is restored (EndDate cleared).
 */
public without sharing class Util_FinancialSystemAccount {
	private static final String ACCOUNT_ENDPOINT = 'api/v1/{0}/crm/Accounts';
	private static final String ACCOUNT_GET_ENDPOINT = 'api/v1/{0}/bulk/CRM/Accounts';
	private static final String ADDRESS_ENDPOINT = 'api/v1/{0}/crm/Addresses';
	private static final String BANK_ACCOUNT_ENDPOINT = 'api/v1/{0}/crm/BankAccounts';
	private static final String RESELLER_UK = '6';
	private static final String CONTACT_ENDPOINT = 'api/v1/{0}/crm/Contacts';
	private static final String MANDATE_ENDPOINT = 'api/v1/{0}/cashflow/DirectDebitMandates';

	public static final Integer ADDRESS_TYPE_VISIT = 1;
	public static final Integer ADDRESS_TYPE_INVOICE = 3;
	public static final Integer ADDRESS_TYPE_DELIVERY = 4;

	// retry back-off: Util_FinancialSystem.nextAttempt
	public static final Integer MAX_ATTEMPTS = Util_FinancialSystem.MAX_ATTEMPTS;

	@TestVisible
	private static final String STATE_ACCOUNT = 'account';
	@TestVisible
	private static final String STATE_VISIT = 'visit';
	@TestVisible
	private static final String STATE_INVOICE = 'invoice';
	@TestVisible
	private static final String STATE_SHIPPING = 'shipping';
	@TestVisible
	private static final String STATE_BANK = 'bank';
	@TestVisible
	private static final String STATE_CONTACT = 'contact:';
	@TestVisible
	private static final String STATE_RETIRED = 'retired:';
	@TestVisible
	private static final String DO_NOT_USE = ' (DO NOT USE)';
	@TestVisible
	private static final String SUFFIX_INVOICE = ' (i)';
	@TestVisible
	private static final String SUFFIX_SHIPPING = ' (s)';
	@TestVisible
	private static final String SUFFIX_MAIN = ' (m)';
	// Exact silently cuts contact names off at these lengths (measured in the acc test division 2026-10-16; Salesforce:
	// FirstName 40, MiddleName 40, LastName 80); the last name is shortened before a suffix so the suffix stays visible
	@TestVisible
	private static final Integer EXACT_FIRSTNAME_MAX = 64;
	@TestVisible
	private static final Integer EXACT_MIDDLENAME_MAX = 30;
	@TestVisible
	private static final Integer EXACT_LASTNAME_MAX = 50;

	public class Result {
		public Id accountId;
		public Boolean success = false;
		/** not attempted (no capacity / not enabled for this org): flag stays, no attempt counted */
		public Boolean postponed = false;
		public Integer calls = 0;
		public List<String> messages = new List<String>();
	}

	// ---------------------------------------------------------------- entry points

	public static List<String> syncAccount(Id accountId) {
		return Util_FinancialSystemAccount.syncAccounts(new Set<Id>{ accountId }, false).get(accountId).messages;
	}

	/**
	 * Syncs the accounts. batchMode = true: stay within the batch budget (FinancialRateLimitMaxPercentage__c),
	 * accounts that do not fit are postponed. batchMode = false ("sync now"): only the hard limit applies.
	 */
	public static Map<Id, Result> syncAccounts(Set<Id> accountIds, Boolean batchMode) {
		Map<Id, Result> results = new Map<Id, Result>();
		List<Util_FinancialSystemAccount.Ctx> contexts = Util_FinancialSystemAccount.load(accountIds);

		Set<Id> limitedAdmins = new Set<Id>();
		for (Util_FinancialSystemAccount.Ctx ctx : contexts) {
			results.put(ctx.acct.Id, ctx.result);
			try {
				Util_FinancialSystemAccount.prepare(ctx);
				if (limitedAdmins.contains(ctx.admin.Id)) {
					ctx.postpone('Rate limit reached for ' + ctx.admin.Name + '; retried in a next run.');
					continue;
				}
				Integer estimate = Util_FinancialSystemAccount.estimateCalls(ctx);
				Util_FinancialSystem.Limits lim = Util_FinancialSystem.getLimits(ctx.admin);
				if (!(batchMode ? lim.hasBatchCapacity(estimate) : lim.hasCapacity(estimate))) {
					ctx.postpone('No financial system capacity left for ' + ctx.admin.Name + ' (' + estimate + ' calls needed); retried in a next run.');
					if (batchMode) {
						limitedAdmins.add(ctx.admin.Id);
					}
					continue;
				}
				Util_FinancialSystemAccount.syncOne(ctx);
			} catch (Util_FinancialSystem.RateLimitException e) {
				// part of the account may have been sent; what succeeded is kept in the state, the rest is retried
				ctx.postpone(e.getMessage());
				if (ctx.admin != null) {
					limitedAdmins.add(ctx.admin.Id);
				}
			} catch (Svc_FinancialSystemSyncAlert.DataException e) {
				ctx.fail(e.getMessage(), Util_Event.LogResultStatus.ERROR, e);
			} catch (Util_System.CustomException e) {
				ctx.fail(e.getMessage(), Util_Event.LogResultStatus.ERROR, e);
			} catch (Util_System.FinancialSyncException e) {
				ctx.fail(e.getMessage(), Util_Event.LogResultStatus.ERROR, e);
			} catch (Exception e) {
				ctx.fail('Unhandled exception occurred: ' + e.getMessage() + ' ' + e.getStackTraceString(), Util_Event.LogResultStatus.UNHANDLED_EXCEPTION, e);
			}
		}
		Util_FinancialSystemAccount.save(contexts);
		return results;
	}

	/**
	 * Marks the accounts for the next Batch_FinancialSystemAccountSync run (and resets the back-off).
	 * A blocked account (FinancialSyncBlocked__c) stays blocked: automatic queueing (order / contact sync) must not
	 * restart an account that failed HARD_FAILURE_LIMIT times.
	 */
	public static void flagAccounts(Set<Id> accountIds) {
		Util_FinancialSystemAccount.flagAccounts(accountIds, false);
	}

	/**
	 * unblock = true: explicit request (button / action) - also lifts the block.
	 */
	public static void flagAccounts(Set<Id> accountIds, Boolean unblock) {
		Set<Id> blocked = new Set<Id>();
		if (!unblock) {
			for (Account acct : [SELECT Id FROM Account WHERE Id IN :accountIds AND FinancialSyncBlocked__c = true WITH SYSTEM_MODE]) {
				blocked.add(acct.Id);
			}
		}
		List<Account> accounts = new List<Account>();
		for (Id accId : accountIds) {
			if (blocked.contains(accId)) {
				accounts.add(new Account(Id = accId, SyncToFinancialSystem__c = true));
			} else {
				accounts.add(new Account(Id = accId, SyncToFinancialSystem__c = true, FinancialSyncAttempts__c = 0, FinancialSyncNextAttempt__c = null,
					FinancialSyncBlocked__c = false, FinancialSyncHardFailures__c = 0));
			}
		}
		Database.update(accounts, false, AccessLevel.SYSTEM_MODE);
	}

	/**
	 * Contact update: handles relations flagged by rau_Contact_AccountContactRelation (name / email / phone changed)
	 * without a full account sync. Relations of accounts that are flagged themselves are left to the account sync.
	 *  - account not in Exact yet         : flag cleared (the first account sync creates the contacts it needs)
	 *  - relation has an Exact contact id : PUT when its fingerprint changed, flag cleared
	 *  - no Exact id, Main/Invoice/Shipping role : account flagged (POST contact + address link in the account sync)
	 *  - no Exact id, other role          : flag cleared
	 * A failed PUT flags the account, so the account sync retries it with back-off.
	 */
	public static void syncFlaggedContacts(Set<Id> relationIds, Boolean batchMode) {
		Map<Id, List<AccountContactRelation>> toSendByAccount = new Map<Id, List<AccountContactRelation>>();
		Map<Id, Account> accounts = new Map<Id, Account>();
		List<AccountContactRelation> toClear = new List<AccountContactRelation>();
		Set<Id> accountsToFlag = new Set<Id>();
		for (AccountContactRelation acr : [
				SELECT Id, AccountId, ContactId, FinancialIdContact__c, Roles, isMainContact__c, isInvoiceContact__c, isShippingContact__c,
					FinancialSystemLastSyncDate__c, Account.Contact_person__c, Account.Contact_Billing__c, Account.Contact_Shipping__c,
					Contact.FirstName, Contact.MiddleName, Contact.LastName, Contact.Email, Contact.Phone,
					Account.Name, Account.Exact_Account_Name__c, Account.Reseller_Name__c, Account.FinancialIdAccount__c,
					Account.SyncToFinancialSystem__c, Account.FinancialSyncState__c
				FROM AccountContactRelation
				WHERE Id IN :relationIds AND Sync_To_Financial_System__c = true
				WITH SYSTEM_MODE]) {
			if (acr.Account.SyncToFinancialSystem__c) {
				continue;
			}
			if (String.isBlank(acr.Account.FinancialIdAccount__c)) {
				toClear.add(new AccountContactRelation(Id = acr.Id, Sync_To_Financial_System__c = false));
			} else if (String.isNotBlank(acr.FinancialIdContact__c) && Util_FinancialSystemAccount.mayRenameRoleContacts(acr)) {
				// a name change of a main / invoice / shipping contact can add or remove an (i) / (s) suffix on another
				accountsToFlag.add(acr.AccountId);
			} else if (String.isNotBlank(acr.FinancialIdContact__c)) {
				if (!toSendByAccount.containsKey(acr.AccountId)) {
					toSendByAccount.put(acr.AccountId, new List<AccountContactRelation>());
					accounts.put(acr.AccountId, acr.Account);
				}
				toSendByAccount.get(acr.AccountId).add(acr);
			} else if (acr.isMainContact__c || acr.isInvoiceContact__c || acr.isShippingContact__c) {
				accountsToFlag.add(acr.AccountId);
			} else {
				toClear.add(new AccountContactRelation(Id = acr.Id, Sync_To_Financial_System__c = false));
			}
		}

		List<Account> stateUpdates = new List<Account>();
		List<Event_Log__c> logs = new List<Event_Log__c>();
		Set<String> namedCredentials = new Set<String>();
		Set<Id> limitedAdmins = new Set<Id>();
		for (Id accountId : toSendByAccount.keySet()) {
			Account acct = accounts.get(accountId);
			List<AccountContactRelation> acrs = toSendByAccount.get(accountId);
			Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller(acct.Reseller_Name__c);
			if (admin == null || admin.FinSysSyncEnabled__c != true || !Util_System.isFinancialSyncAllowed(admin)) {
				// the account sync reports why this account cannot be synchronised
				accountsToFlag.add(accountId);
				continue;
			}
			Util_FinancialSystem.Limits lim = Util_FinancialSystem.getLimits(admin);
			if (limitedAdmins.contains(admin.Id) || !(batchMode ? lim.hasBatchCapacity(acrs.size()) : lim.hasCapacity(acrs.size()))) {
				// no capacity: stays flagged for a next run
				limitedAdmins.add(admin.Id);
				continue;
			}
			namedCredentials.add(Util_FinancialSystem.namedCredential(admin, Util_FinancialSystem.CredentialPurpose.SYNC));
			Event_Log__c log = Util_Event.getLog(null, 'S', 'E', 'Account', 'contact2Exact', accountId, acct.Exact_Account_Name__c, null);
			log.Message__c = '';
			Map<String, String> state = Util_FinancialSystemAccount.readState(acct.FinancialSyncState__c);
			String endpoint = String.format(CONTACT_ENDPOINT, new List<String>{ admin.Subscription25__Twinfield_Company_Code__c });
			Integer calls = 0;
			Boolean failed = false;
			for (AccountContactRelation acr : acrs) {
				String stateKey = STATE_CONTACT + acr.ContactId;
				String previous = state.get(stateKey);
				Util_FinancialSystemAccount.ContactRequest req = new Util_FinancialSystemAccount.ContactRequest(acct.FinancialIdAccount__c, acr,
					Util_FinancialSystemAccount.isRetired(acr, acct), previous);
				try {
					if (req.fingerprint != state.get(stateKey)) {
						Util_FinancialSystem.doRequest(admin, endpoint + '(guid\'' + acr.FinancialIdContact__c + '\')', null, 'PUT', req.body, log.GUID__c);
						calls++;
					}
					state.put(stateKey, req.fingerprint);
					toClear.add(new AccountContactRelation(Id = acr.Id, Sync_To_Financial_System__c = false,
						FinancialSystemLastSyncDate__c = req.fingerprint != previous ? System.now() : acr.FinancialSystemLastSyncDate__c));
				} catch (Util_FinancialSystem.RateLimitException e) {
					// the rest stays flagged for a next run
					limitedAdmins.add(admin.Id);
					log.Message__c += e.getMessage() + '\n';
					break;
				} catch (Util_System.FinancialSyncException e) {
					failed = true;
					accountsToFlag.add(accountId);
					log.Message__c += 'Contact ' + acr.ContactId + ': ' + e.getMessage() + '\n';
				}
			}
			if (calls > 0) {
				stateUpdates.add(new Account(Id = accountId, FinancialSyncState__c = JSON.serialize(state)));
			}
			if (calls > 0 || failed) {
				log.Result_Status__c = failed ? Util_Event.LogResultStatus.ERROR.name() : log.Result_Status__c;
				log.Integration_Status__c = Util_Event.LogEventStatus.PROCESSED.name();
				log.extId__c = acct.FinancialIdAccount__c;
				log.Message__c = (log.Message__c + 'Calls: ' + calls).left(131072);
				logs.add(log);
			}
		}

		if (!toClear.isEmpty()) {
			Database.update(toClear, false, AccessLevel.SYSTEM_MODE);
		}
		if (!stateUpdates.isEmpty()) {
			Database.update(stateUpdates, false, AccessLevel.SYSTEM_MODE);
		}
		if (!accountsToFlag.isEmpty()) {
			Util_FinancialSystemAccount.flagAccounts(accountsToFlag);
		}
		Util_FinancialSystem.saveLimits();
		if (!logs.isEmpty()) {
			Util_FinancialSystem.saveLogs(logs, namedCredentials, null);
		}
	}

	// ---------------------------------------------------------------- context

	@TestVisible
	private class Ctx {
		Account acct;
		Subscription25__Administration__c admin;
		Event_Log__c log;
		Result result = new Result();
		Map<String, String> state = new Map<String, String>();
		Map<String, String> newState;
		Map<Id, AccountContactRelation> acrByContact = new Map<Id, AccountContactRelation>();
		Map<Id, AccountContactRelation> acrsToUpdate = new Map<Id, AccountContactRelation>();
		Boolean accountDirty = false;
		// Exact contacts retired in this run (Account.FinancialContactsToRetire__c)
		Set<String> retiredIds = new Set<String>();
		Boolean isNewExactAccount = false;
		Boolean matched = false;
		String exactMainContact;
		// contacts of the Exact account, read once per sync when a relation has no Exact contact id yet
		List<Util_FinancialSystemAccount.ExactContact> exactContacts;
		List<String> warnings = new List<String>();
		Boolean failed = false;
		// failures and warnings with their alert category (Svc_FinancialSystemSyncAlert)
		List<Svc_FinancialSystemSyncAlert.Issue> issues = new List<Svc_FinancialSystemSyncAlert.Issue>();

		void postpone(String message) {
			this.result.postponed = true;
			this.result.messages.add(message);
			this.log.Result_Status__c = Util_Event.LogResultStatus.WARNING.name();
			this.log.Integration_Status__c = Util_Event.LogEventStatus.PENDING.name();
			this.log.Message__c += message + '\n';
		}

		void fail(String message, Util_Event.LogResultStatus status, Exception e) {
			this.failed = true;
			this.issues.add(new Svc_FinancialSystemSyncAlert.Issue(Svc_FinancialSystemSyncAlert.categorize(e), message));
			this.result.messages.add(message);
			this.log.Result_Status__c = status.name();
			this.log.Message__c += message + '\n';
		}

		void warn(String message) {
			this.warn(message, null);
		}

		void warn(String message, Exception e) {
			this.issues.add(new Svc_FinancialSystemSyncAlert.Issue(
				e == null ? Svc_FinancialSystemSyncAlert.Category.TECHNICAL : Svc_FinancialSystemSyncAlert.categorize(e), message));
			this.warnings.add(message);
			this.result.messages.add(message);
			this.log.Result_Status__c = Util_Event.LogResultStatus.WARNING.name();
			this.log.Message__c += message + '\n';
		}
	}

	private static List<Util_FinancialSystemAccount.Ctx> load(Set<Id> accountIds) {
		List<Account> accounts = [
			SELECT Id, Name, RecordType.DeveloperName, VAT_Number__c, CoC_Number__c, Reseller_Name__c, Block_Syncing_Exact__c,
				Payment_Method_Contracts__c, Exact_Account_Name__c,
				BillingStreet, BillingPostalCode, BillingCity, BillingCountryCode, Billing_Phone__c, Billing_Email__c,
				useInvoiceAddress__c, InvoiceAddress__Street__s, InvoiceAddress__PostalCode__s, InvoiceAddress__City__s, InvoiceAddress__CountryCode__s,
				useShippingAddress__c, ShippingStreet, ShippingPostalCode, ShippingCity, ShippingCountryCode,
				Bank_Account_Number__c, Bank_Account__c,
				FinancialDebtorCheck__c, FinancialNumberOfDebtors__c, FinancialReplaceDebtorNumber__c,
				FinancialDebtorNumber__c, FinancialDebtorNumberPrevious__c, FinancialIdAccount__c,
				FinancialIdVisitingAddress__c, FinancialIdInvoiceAddress__c, FinancialIdShippingAddress__c, FinancialIdBankAccount__c, FinancialIdBankMandate__c,
				FinancialAccountClassification1__c, FinancialAccountClassification2__c, FinancialAccountClassification3__c,
				SyncToFinancialSystem__c, FinancialSyncState__c, FinancialSyncAttempts__c, FinancialSyncNextAttempt__c, FinancialSyncLastError__c,
				FinancialContactsToRetire__c,
				Contact_person__c, Contact_Billing__c, Contact_Shipping__c,
				OwnerId, FinancialSyncBlocked__c, FinancialSyncHardFailures__c
			FROM Account
			WHERE Id IN :accountIds
			WITH SYSTEM_MODE
			ORDER BY Name
		];

		Set<Id> contactIds = new Set<Id>();
		for (Account acct : accounts) {
			for (Id cid : new List<Id>{ acct.Contact_person__c, acct.Contact_Billing__c, acct.Contact_Shipping__c }) {
				if (cid != null) {
					contactIds.add(cid);
				}
			}
		}
		Map<Id, Map<Id, AccountContactRelation>> acrs = new Map<Id, Map<Id, AccountContactRelation>>();
		for (AccountContactRelation acr : [
				SELECT Id, AccountId, ContactId, FinancialIdContact__c, Sync_To_Financial_System__c, Roles,
					Contact.FirstName, Contact.MiddleName, Contact.LastName, Contact.Email, Contact.Phone
				FROM AccountContactRelation
				WHERE AccountId IN :accountIds AND (ContactId IN :contactIds OR Sync_To_Financial_System__c = true)
				WITH SYSTEM_MODE]) {
			if (!acrs.containsKey(acr.AccountId)) {
				acrs.put(acr.AccountId, new Map<Id, AccountContactRelation>());
			}
			acrs.get(acr.AccountId).put(acr.ContactId, acr);
		}

		List<Util_FinancialSystemAccount.Ctx> contexts = new List<Util_FinancialSystemAccount.Ctx>();
		for (Account acct : accounts) {
			Util_FinancialSystemAccount.Ctx ctx = new Util_FinancialSystemAccount.Ctx();
			ctx.acct = acct;
			ctx.result.accountId = acct.Id;
			ctx.log = Util_Event.getLog(null, 'S', 'E', 'Account', 'sync2Exact', acct.Id, acct.Exact_Account_Name__c, null);
			ctx.state = Util_FinancialSystemAccount.readState(acct.FinancialSyncState__c);
			ctx.newState = ctx.state.clone();
			if (acrs.containsKey(acct.Id)) {
				ctx.acrByContact = acrs.get(acct.Id);
			}
			contexts.add(ctx);
		}
		return contexts;
	}

	// ---------------------------------------------------------------- validation + planning

	/**
	 * Direct debit needs bank details (and an Exact mandate), except for the UK reseller: direct debit does not
	 * work in Exact UK (it runs via the payment provider), so no bank account / mandate is required there.
	 */
	/** Direct debit without a complete bank account (checked unless the user may skip data checks). */
	private static Boolean missesBankDetails(Account acct) {
		return !FeatureManagement.checkPermission('cp_miIntegrationSkipDataCheck') && Util_FinancialSystemAccount.requiresBankDetails(acct)
			&& (String.isBlank(acct.Bank_Account_Number__c) || String.isBlank(acct.Bank_Account__c));
	}

	@TestVisible
	private static Boolean requiresBankDetails(Account acct) {
		return Util_System.requireBankDetails.contains(acct.Payment_Method_Contracts__c) && acct.Reseller_Name__c != RESELLER_UK;
	}

	/**
	 * Validates the account (same rules as Util_Exact) and resolves the administration.
	 */
	@TestVisible
	private static void prepare(Util_FinancialSystemAccount.Ctx ctx) {
		Account acct = ctx.acct;
		if (!FeatureManagement.checkPermission('cp_miIntegrationSkipDataCheck')) {
			if (acct.Reseller_Name__c == '1' && acct.RecordType.DeveloperName != 'B2C' && acct.BillingCountryCode == 'NL' && acct.Block_Syncing_Exact__c) {
				throw new Svc_FinancialSystemSyncAlert.DataException('This account is not validated by Web Services, this validation has to be completed before this account can be synchronised.');
			} else if (String.isBlank(acct.BillingCountryCode) || String.isBlank(acct.BillingStreet) || String.isBlank(acct.BillingPostalCode) || String.isBlank(acct.BillingCity)) {
				throw new Svc_FinancialSystemSyncAlert.DataException('This account can not be synchronised because the establishment / billing address is not filled in.');
			}
		}

		Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller(acct.Reseller_Name__c);
		if (admin == null || admin.FinSysSyncEnabled__c != true) {
			throw new Util_System.CustomException('This accounts reseller does not synchronize with Exact');
		}
		ctx.admin = admin;
		if (!Util_System.isFinancialSyncAllowed(admin)) {
			throw new Util_System.CustomException('This is a sandbox and administration ' + admin.Name + ' has no acceptance environment configured - Exact sync is blocked.');
		}
	}

	/**
	 * Calls this account will (at most) need, given what changed since the last sync.
	 */
	@TestVisible
	private static Integer estimateCalls(Util_FinancialSystemAccount.Ctx ctx) {
		Account acct = ctx.acct;
		Integer calls = 0;
		Boolean isNew = String.isBlank(acct.FinancialIdAccount__c);
		if (Util_FinancialSystemAccount.needsMatch(acct)) {
			calls++;
		}
		calls++; // account POST / PUT (a PUT is skipped when nothing changed)
		calls += Util_FinancialSystemAccount.contactsToSync(ctx).size();
		if (!isNew && Util_FinancialSystemAccount.needsContactMatch(ctx)) {
			calls++; // GET the Exact account's contacts once
		}
		calls += Svc_FinancialSystemContactRemoval.readEntries(acct.FinancialContactsToRetire__c).size();
		calls++; // main contact on the account
		calls += String.isBlank(acct.FinancialIdVisitingAddress__c) ? 2 : 1; // visit address: (GET Main) + PUT
		if (Util_FinancialSystemAccount.invoiceAddressDiffers(acct) || String.isNotBlank(acct.FinancialIdInvoiceAddress__c)) {
			calls += String.isBlank(acct.FinancialIdInvoiceAddress__c) && !isNew ? 2 : 1; // (GET Main) + POST/PUT
		}
		if (Util_FinancialSystemAccount.shippingAddressDiffers(acct) || String.isNotBlank(acct.FinancialIdShippingAddress__c)) {
			calls += String.isBlank(acct.FinancialIdShippingAddress__c) && !isNew ? 2 : 1;
		}
		if (String.isNotBlank(acct.Bank_Account_Number__c)) {
			calls += isNew ? 2 : 4; // (GET) + POST/PUT, + mandate lookup + mandate
		}
		return calls;
	}

	private static Boolean needsMatch(Account acct) {
		return !acct.FinancialDebtorCheck__c && !acct.FinancialReplaceDebtorNumber__c;
	}

	/**
	 * Role contacts. ONE place that knows where the roles come from, because the Account lookups Contact_person__c /
	 * Contact_Billing__c / Contact_Shipping__c are to be removed later (roles then come from the AccountContactRelation only).
	 * The Exact account's main contact is the invoice contact (fallback when there is none: the Main-role contact).
	 */
	@TestVisible
	private static Id exactMainId(Account acct) {
		return acct.Contact_Billing__c != null ? acct.Contact_Billing__c : acct.Contact_person__c;
	}

	/** The Main-role contact (no longer the Exact main contact; gets " (m)" when it clashes with it). */
	@TestVisible
	private static Id mainRoleId(Account acct) {
		return acct.Contact_person__c;
	}

	/** The Delivery address' contact: the shipping contact, otherwise the Exact main contact. */
	@TestVisible
	private static Id shippingContactId(Account acct) {
		return acct.Contact_Shipping__c != null ? acct.Contact_Shipping__c : Util_FinancialSystemAccount.exactMainId(acct);
	}

	private static List<Id> contactIds(Account acct) {
		List<Id> ids = new List<Id>();
		for (Id cid : new List<Id>{ acct.Contact_person__c, acct.Contact_Billing__c, acct.Contact_Shipping__c }) {
			if (cid != null && !ids.contains(cid)) {
				ids.add(cid);
			}
		}
		return ids;
	}

	/** The main / invoice / shipping contact, plus any other flagged relation that has an Exact contact. */
	private static List<Id> contactsToSync(Util_FinancialSystemAccount.Ctx ctx) {
		List<Id> ids = Util_FinancialSystemAccount.contactIds(ctx.acct);
		for (AccountContactRelation acr : ctx.acrByContact.values()) {
			if (acr.Sync_To_Financial_System__c == true && String.isNotBlank(acr.FinancialIdContact__c) && !ids.contains(acr.ContactId)) {
				ids.add(acr.ContactId);
			}
		}
		return ids;
	}

	/** A contact to sync has no Exact contact id yet: the Exact account's contacts are read to match it. */
	private static Boolean needsContactMatch(Util_FinancialSystemAccount.Ctx ctx) {
		for (Id cid : Util_FinancialSystemAccount.contactIds(ctx.acct)) {
			AccountContactRelation acr = ctx.acrByContact.get(cid);
			if (acr != null && String.isBlank(acr.FinancialIdContact__c)) {
				return true;
			}
		}
		return false;
	}

	/** Own invoice address: only when "Use different Invoice Address" is on, otherwise it is the establishment address. */
	@TestVisible
	private static Boolean hasInvoiceAddress(Account acct) {
		return acct.useInvoiceAddress__c == true && String.isNotBlank(acct.InvoiceAddress__Street__s) && String.isNotBlank(acct.InvoiceAddress__City__s);
	}

	/** Own shipping address: only when "Use different Shipping Address" is on, otherwise it is the establishment address. */
	@TestVisible
	private static Boolean hasShippingAddress(Account acct) {
		return acct.useShippingAddress__c == true && String.isNotBlank(acct.ShippingStreet) && String.isNotBlank(acct.ShippingCity);
	}

	/**
	 * The invoice address (invoice address when used, otherwise the establishment address) or its contact
	 * differs from the establishment address + main contact: an Exact invoice address is needed.
	 */
	@TestVisible
	private static Boolean invoiceAddressDiffers(Account acct) {
		Boolean addressDiffers = Util_FinancialSystemAccount.hasInvoiceAddress(acct) && (acct.InvoiceAddress__Street__s != acct.BillingStreet
			|| acct.InvoiceAddress__PostalCode__s != acct.BillingPostalCode || acct.InvoiceAddress__City__s != acct.BillingCity
			|| acct.InvoiceAddress__CountryCode__s != acct.BillingCountryCode);
		// the invoice contact is the Exact main contact, so only the address can differ
		return addressDiffers;
	}

	/** Same as invoiceAddressDiffers, for the shipping address and contact. */
	@TestVisible
	private static Boolean shippingAddressDiffers(Account acct) {
		Boolean addressDiffers = Util_FinancialSystemAccount.hasShippingAddress(acct) && (acct.ShippingStreet != acct.BillingStreet
			|| acct.ShippingPostalCode != acct.BillingPostalCode || acct.ShippingCity != acct.BillingCity
			|| acct.ShippingCountryCode != acct.BillingCountryCode);
		Boolean contactDiffers = acct.Contact_Shipping__c != null && acct.Contact_Shipping__c != Util_FinancialSystemAccount.exactMainId(acct);
		return addressDiffers || contactDiffers;
	}

	// ---------------------------------------------------------------- sync of one account

	private static void syncOne(Util_FinancialSystemAccount.Ctx ctx) {
		Account acct = ctx.acct;
		String division = ctx.admin.Subscription25__Twinfield_Company_Code__c;
		String guid = ctx.log.GUID__c;

		// 1. duplicate prevention: look for an existing Exact account (only for unchecked accounts)
		if (Util_FinancialSystemAccount.needsMatch(acct)) {
			Util_FinancialSystemAccount.matchAccount(ctx, division, guid);
		}

		// 2. the account itself
		Util_FinancialSystemAccount.syncAccountRecord(ctx, division, guid);

		// 3. contacts (main / invoice / shipping + changed ones with an Exact id), each as its own Exact contact
		for (Id cid : Util_FinancialSystemAccount.contactsToSync(ctx)) {
			try {
				Util_FinancialSystemAccount.syncContact(ctx, cid, division, guid);
			} catch (Util_System.FinancialSyncException e) {
				ctx.warn('Contact: ' + e.getMessage(), e);
			}
		}

		// 3b. Exact contacts of deleted relations (deleted / merged contact, removed relation)
		Util_FinancialSystemAccount.retireRemovedContacts(ctx, division, guid);

		// 4. main contact on the Exact account
		String mainExactId = Util_FinancialSystemAccount.exactContactId(ctx, Util_FinancialSystemAccount.exactMainId(acct));
		if (String.isNotBlank(mainExactId) && mainExactId != ctx.exactMainContact) {
			try {
				Map<String, Object> body = new Map<String, Object>{ 'MainContact' => mainExactId };
				Util_FinancialSystem.doRequest(ctx.admin, String.format(ACCOUNT_ENDPOINT, new List<String>{ division }) + '(guid\'' + acct.FinancialIdAccount__c + '\')',
					null, 'PUT', JSON.serialize(body), guid);
				ctx.result.calls++;
				ctx.exactMainContact = mainExactId;
			} catch (Util_System.FinancialSyncException e) {
				ctx.warn('Main contact: ' + e.getMessage(), e);
			}
		}
		ctx.newState.put(STATE_ACCOUNT, Util_FinancialSystemAccount.hash(new Util_FinancialSystemAccount.ExactAccount(acct, ctx.exactMainContact)));

		// 5. invoice and shipping address (created / updated when needed, deleted when no longer needed)
		for (Integer addressType : new List<Integer>{ ADDRESS_TYPE_VISIT, ADDRESS_TYPE_INVOICE, ADDRESS_TYPE_DELIVERY }) {
			try {
				Util_FinancialSystemAccount.syncAddress(ctx, addressType, division, guid);
			} catch (Util_System.FinancialSyncException e) {
				ctx.warn((addressType == ADDRESS_TYPE_VISIT ? 'Visit' : addressType == ADDRESS_TYPE_INVOICE ? 'Invoice' : 'Shipping') + ' address: ' + e.getMessage(), e);
			}
		}

		// 6. bank account and mandate - never blocks the account (soft warning: the account stays flagged and is
		//    retried; a changed Bank_Account_Number__c re-flags it via rbb_Account)
		if (Util_FinancialSystemAccount.missesBankDetails(acct)) {
			ctx.warn('Bank account / mandate: the bank account is not filled in; synchronised without bank account and mandate.');
		} else if (String.isNotBlank(acct.Bank_Account_Number__c)) {
			try {
				Util_FinancialSystemAccount.syncBank(ctx, division, guid);
			} catch (Util_System.FinancialSyncException e) {
				ctx.warn('Bank account / mandate: ' + e.getMessage());
			}
		}
	}

	private static void matchAccount(Util_FinancialSystemAccount.Ctx ctx, String division, String guid) {
		Account acct = ctx.acct;
		// with the establishment address: the match looks for an Exact account with that name + address
		Util_FinancialSystemAccount.ExactAccount exactAcct = new Util_FinancialSystemAccount.ExactAccount(acct, null, true);
		List<String> filters = new List<String>();
		if (String.isNotBlank(acct.FinancialIdAccount__c)) {
			filters.add('(ID eq guid\'' + acct.FinancialIdAccount__c + '\')');
		}
		if (String.isNotBlank(exactAcct.Code)) {
			filters.add('(Code eq \'' + ('                  ' + exactAcct.Code).right(18) + '\')');
		}
		String name = Util_FinancialSystem.odataString(exactAcct.Name);
		String line1 = Util_FinancialSystem.odataString(exactAcct.AddressLine1);
		if (String.isNotBlank(name) && String.isNotBlank(line1)) {
			List<String> nameFilter = new List<String>{ '(Name eq \'' + name + '\')', '(AddressLine1 eq \'' + line1 + '\')' };
			String postcode = Util_FinancialSystem.odataString(exactAcct.Postcode);
			String city = Util_FinancialSystem.odataString(exactAcct.City);
			if (String.isNotBlank(postcode)) {
				nameFilter.add('(Postcode eq \'' + postcode + '\')');
			}
			if (String.isNotBlank(city)) {
				nameFilter.add('(City eq \'' + city + '\')');
			}
			if (String.isNotBlank(postcode) || String.isNotBlank(city)) {
				filters.add('(' + String.join(nameFilter, ' and ') + ')');
			}
		}
		if (filters.isEmpty()) {
			return;
		}

		Map<String, String> params = new Map<String, String>{
			'$select' => 'ID,Code,Name,AddressLine1,Postcode,City,MainContact',
			'$filter' => String.join(filters, ' or '),
			'$orderby' => 'Code desc'
		};
		String response = Util_FinancialSystem.doRequest(ctx.admin, String.format(ACCOUNT_ENDPOINT, new List<String>{ division }), params, 'GET', null, guid);
		ctx.result.calls++;
		acct.FinancialDebtorCheck__c = true;
		acct.FinancialReplaceDebtorNumber__c = false;
		ctx.accountDirty = true;
		if (String.isBlank(response)) {
			return;
		}
		Util_FinancialSystemAccount.ExactGetAccounts found = (Util_FinancialSystemAccount.ExactGetAccounts) JSON.deserialize(response, Util_FinancialSystemAccount.ExactGetAccounts.class);
		if (found == null || found.results == null || found.results.isEmpty()) {
			return;
		}
		Util_FinancialSystemAccount.ExactGetAccount hit = found.results[0];

		// one Exact account may never be linked to more than one Salesforce account
		List<Account> others = [
			SELECT Id, Name FROM Account
			WHERE FinancialIdAccount__c = :hit.ID AND Id != :acct.Id
			WITH SYSTEM_MODE LIMIT 1
		];
		if (!others.isEmpty()) {
			throw new Svc_FinancialSystemSyncAlert.DataException('Exact account ' + hit.Code + ' (' + hit.Name + ') is already linked to Salesforce account '
				+ others[0].Name + ' (' + others[0].Id + '); check for a duplicate account before syncing.');
		}

		acct.FinancialNumberOfDebtors__c = found.results.size();
		if (acct.FinancialIdAccount__c != hit.ID) {
			acct.FinancialIdAccount__c = hit.ID;
			Util_FinancialSystemAccount.resetChildIds(ctx);
		}
		if (String.isNotBlank(hit.Code) && acct.FinancialDebtorNumber__c != hit.Code) {
			acct.FinancialDebtorNumber__c = hit.Code;
		}
		ctx.exactMainContact = hit.MainContact;
		ctx.matched = true;
	}

	/** The Exact account changed: all ids and fingerprints of its children are void. */
	private static void resetChildIds(Util_FinancialSystemAccount.Ctx ctx) {
		Account acct = ctx.acct;
		acct.FinancialIdVisitingAddress__c = null;
		acct.FinancialIdInvoiceAddress__c = null;
		acct.FinancialIdShippingAddress__c = null;
		acct.FinancialIdBankAccount__c = null;
		acct.FinancialIdBankMandate__c = null;
		for (AccountContactRelation acr : ctx.acrByContact.values()) {
			if (String.isNotBlank(acr.FinancialIdContact__c)) {
				acr.FinancialIdContact__c = null;
				ctx.acrsToUpdate.put(acr.Id, acr);
			}
		}
		ctx.newState = new Map<String, String>();
		ctx.accountDirty = true;
	}

	private static void syncAccountRecord(Util_FinancialSystemAccount.Ctx ctx, String division, String guid) {
		Account acct = ctx.acct;
		String endpoint = String.format(ACCOUNT_ENDPOINT, new List<String>{ division });
		if (String.isBlank(acct.FinancialIdAccount__c)) {
			// a new Exact account gets the establishment address once (its visit address); later the address step maintains it
			Util_FinancialSystemAccount.ExactAccount body = new Util_FinancialSystemAccount.ExactAccount(acct, null, true);
			String response = Util_FinancialSystem.doRequest(ctx.admin, endpoint, null, 'POST', Util_FinancialSystemAccount.accountPayload(body, false), guid);
			ctx.result.calls++;
			Util_FinancialSystemAccount.ExactGetAccount created = (Util_FinancialSystemAccount.ExactGetAccount) JSON.deserialize(response, Util_FinancialSystemAccount.ExactGetAccount.class);
			acct.FinancialIdAccount__c = created.ID;
			acct.FinancialDebtorCheck__c = true;
			acct.FinancialReplaceDebtorNumber__c = false;
			acct.FinancialNumberOfDebtors__c = 1;
			ctx.isNewExactAccount = true;
			Util_FinancialSystemAccount.resetChildIds(ctx);
			String code = created.Code;
			if (String.isBlank(code)) {
				code = Util_FinancialSystemAccount.getDebtorNumber(ctx, created.ID, division, guid);
			}
			acct.FinancialDebtorNumber__c = code == null ? null : code.trim();
			ctx.exactMainContact = created.MainContact;
			return;
		}
		Util_FinancialSystemAccount.ExactAccount body = new Util_FinancialSystemAccount.ExactAccount(acct, ctx.exactMainContact != null ? ctx.exactMainContact : Util_FinancialSystemAccount.exactContactId(ctx, Util_FinancialSystemAccount.exactMainId(acct)));
		if (!ctx.matched && String.isBlank(body.AccountManager) && Util_FinancialSystemAccount.hash(body) == ctx.state.get(STATE_ACCOUNT)) {
			// (with a default account manager the account is sent every time, so Exact gets it again)
			// unchanged since the last sync
			ctx.exactMainContact = body.MainContact;
			return;
		}
		// MainContact is not sent here but set in step 4, after the contacts: a stored contact id may no longer exist in
		// Exact ("Ongeldige referentie: Hoofdcontactpersoon" fails the whole account) and an empty one clears it in Exact
		Util_FinancialSystem.doRequest(ctx.admin, endpoint + '(guid\'' + acct.FinancialIdAccount__c + '\')', null, 'PUT', Util_FinancialSystemAccount.accountPayload(body, true), guid);
		ctx.result.calls++;
		// main contact in Exact: known from the match, or the one this sync set before (its contact fingerprint exists);
		// otherwise unknown, so step 4 sets it: after an account PUT the main contact is always set again (corrects drift in Exact)
		if (!ctx.matched) {
			ctx.exactMainContact = null;
		}
	}

	private static String getDebtorNumber(Util_FinancialSystemAccount.Ctx ctx, String exactId, String division, String guid) {
		Map<String, String> params = new Map<String, String>{
			'$filter' => 'ID eq guid\'' + exactId + '\'',
			'$select' => 'Code'
		};
		String response = Util_FinancialSystem.doRequest(ctx.admin, String.format(ACCOUNT_GET_ENDPOINT, new List<String>{ division }), params, 'GET', null, guid);
		ctx.result.calls++;
		Util_FinancialSystemAccount.ExactGetAccounts found = (Util_FinancialSystemAccount.ExactGetAccounts) JSON.deserialize(response, Util_FinancialSystemAccount.ExactGetAccounts.class);
		return (found == null || found.results == null || found.results.isEmpty()) ? null : found.results[0].Code;
	}

	private static String exactContactId(Util_FinancialSystemAccount.Ctx ctx, Id contactId) {
		if (contactId == null || !ctx.acrByContact.containsKey(contactId)) {
			return null;
		}
		return ctx.acrByContact.get(contactId).FinancialIdContact__c;
	}

	private static void syncContact(Util_FinancialSystemAccount.Ctx ctx, Id contactId, String division, String guid) {
		AccountContactRelation acr = ctx.acrByContact.get(contactId);
		if (acr == null) {
			ctx.warn('Contact ' + contactId + ' has no relation with this account and is not synced.');
			return;
		}
		String suffix = Util_FinancialSystemAccount.nameSuffix(ctx, contactId);
		Util_FinancialSystemAccount.ExactContact body = new Util_FinancialSystemAccount.ExactContact(ctx.acct.FinancialIdAccount__c, acr.Contact, suffix);
		String stateKey = STATE_CONTACT + contactId;
		Util_FinancialSystemAccount.ContactRequest req = new Util_FinancialSystemAccount.ContactRequest(ctx.acct.FinancialIdAccount__c, acr,
			String.isNotBlank(acr.FinancialIdContact__c) && Util_FinancialSystemAccount.isRetired(acr, ctx.acct), ctx.state.get(stateKey), suffix);
		String fingerprint = req.fingerprint;
		String endpoint = String.format(CONTACT_ENDPOINT, new List<String>{ division });
		if (String.isNotBlank(acr.FinancialIdContact__c) && fingerprint != ctx.state.get(stateKey)) {
			try {
				Util_FinancialSystem.doRequest(ctx.admin, endpoint + '(guid\'' + acr.FinancialIdContact__c + '\')', null, 'PUT', req.body, guid);
				ctx.result.calls++;
				acr.FinancialSystemLastSyncDate__c = System.now();
				acr.Sync_To_Financial_System__c = false;
				ctx.acrsToUpdate.put(acr.Id, acr);
				ctx.newState.put(stateKey, fingerprint);
				return;
			} catch (Util_System.FinancialSyncException e) {
				ctx.result.calls++;
				// Exact answers 403 Forbidden (seen in acc 2026-10-15) or 404 for a contact id it does not have; a 403 can also be
				// a real permission problem, so the id only counts as gone when it is not among the account's Exact contacts
				Integer status = Util_FinancialSystem.lastErrorStatus;
				if ((status != 403 && status != 404) || Util_FinancialSystemAccount.isExactContactOfAccount(ctx, acr.FinancialIdContact__c, division, guid)) {
					throw e;
				}
				// the stored Exact contact no longer exists (deleted / merged in Exact): match or create it again
				acr.FinancialIdContact__c = null;
				acr.Sync_To_Financial_System__c = false;
				ctx.acrsToUpdate.put(acr.Id, acr);
				if (Util_FinancialSystemAccount.isRetired(acr, ctx.acct)) {
					// nothing left to retire: the relation simply loses its Exact contact
					ctx.newState.remove(stateKey);
					return;
				}
			}
		}
		if (String.isBlank(acr.FinancialIdContact__c)) {
			Util_FinancialSystemAccount.ExactContact match = ctx.isNewExactAccount ? null
				: Util_FinancialSystemAccount.matchExactContact(ctx, acr, division, guid);
			if (match != null) {
				acr.FinancialIdContact__c = match.ID;
				Util_FinancialSystem.doRequest(ctx.admin, endpoint + '(guid\'' + match.ID + '\')', null, 'PUT', req.body, guid);
			} else {
				String response = Util_FinancialSystem.doRequest(ctx.admin, endpoint, null, 'POST', JSON.serialize(body), guid);
				Util_FinancialSystemAccount.ExactContact created = (Util_FinancialSystemAccount.ExactContact) JSON.deserialize(response, Util_FinancialSystemAccount.ExactContact.class);
				acr.FinancialIdContact__c = created.ID;
			}
			ctx.result.calls++;
			acr.FinancialSystemLastSyncDate__c = System.now();
			acr.Sync_To_Financial_System__c = false;
			ctx.acrsToUpdate.put(acr.Id, acr);
		} else if (acr.Sync_To_Financial_System__c == true) {
			acr.Sync_To_Financial_System__c = false;
			ctx.acrsToUpdate.put(acr.Id, acr);
		}
		ctx.newState.put(stateKey, fingerprint);
	}

	/**
	 * An existing Exact contact of this account for the relation: same email (case-insensitive), else same first + last
	 * name. Contacts already linked to another relation of the account are never used twice. Null = create a new one.
	 */
	@TestVisible
	private static Util_FinancialSystemAccount.ExactContact matchExactContact(Util_FinancialSystemAccount.Ctx ctx, AccountContactRelation acr, String division, String guid) {
		Util_FinancialSystemAccount.loadExactContacts(ctx, division, guid);
		Set<String> used = new Set<String>();
		for (AccountContactRelation other : ctx.acrByContact.values()) {
			if (other.Id != acr.Id && String.isNotBlank(other.FinancialIdContact__c)) {
				used.add(other.FinancialIdContact__c.toLowerCase());
			}
		}
		String email = acr.Contact?.Email == null ? null : acr.Contact.Email.trim().toLowerCase();
		// as Exact stores it (names longer than Exact allows are cut off there)
		String name = Util_FinancialSystemAccount.nameKey(acr.Contact?.FirstName?.left(EXACT_FIRSTNAME_MAX), acr.Contact?.LastName?.left(EXACT_LASTNAME_MAX));
		Util_FinancialSystemAccount.ExactContact byName;
		for (Util_FinancialSystemAccount.ExactContact c : ctx.exactContacts) {
			if (String.isBlank(c.ID) || used.contains(c.ID.toLowerCase())) {
				continue;
			}
			if (String.isNotBlank(email) && String.isNotBlank(c.Email) && c.Email.trim().toLowerCase() == email) {
				return c;
			}
			if (byName == null && String.isNotBlank(name) && Util_FinancialSystemAccount.nameKey(c.FirstName, c.LastName) == name) {
				byName = c;
			}
		}
		return byName;
	}

	/** Reads the Exact account's contacts once per sync (one GET). */
	private static void loadExactContacts(Util_FinancialSystemAccount.Ctx ctx, String division, String guid) {
		if (ctx.exactContacts != null) {
			return;
		}
		Map<String, String> params = new Map<String, String>{
			'$select' => 'ID,FirstName,MiddleName,LastName,Email',
			'$filter' => 'Account eq guid\'' + ctx.acct.FinancialIdAccount__c + '\''
		};
		String response = Util_FinancialSystem.doRequest(ctx.admin, String.format(CONTACT_ENDPOINT, new List<String>{ division }), params, 'GET', null, guid);
		ctx.result.calls++;
		Util_FinancialSystemAccount.ExactContacts found = String.isBlank(response) ? null
			: (Util_FinancialSystemAccount.ExactContacts) JSON.deserialize(response, Util_FinancialSystemAccount.ExactContacts.class);
		ctx.exactContacts = found == null || found.results == null ? new List<Util_FinancialSystemAccount.ExactContact>() : found.results;
	}

	/** The Exact contact id belongs to this account in Exact. */
	private static Boolean isExactContactOfAccount(Util_FinancialSystemAccount.Ctx ctx, String exactContactId, String division, String guid) {
		Util_FinancialSystemAccount.loadExactContacts(ctx, division, guid);
		for (Util_FinancialSystemAccount.ExactContact c : ctx.exactContacts) {
			if (String.isNotBlank(c.ID) && c.ID.equalsIgnoreCase(exactContactId)) {
				return true;
			}
		}
		return false;
	}

	/** Last name as Exact stores it (max EXACT_LASTNAME_MAX): shortened so the suffix fits behind it. */
	@TestVisible
	private static String exactLastName(String lastName, String suffix) {
		String base = lastName == null ? '' : lastName;
		return base.left(EXACT_LASTNAME_MAX - suffix.length()).trim() + suffix;
	}

	/** First + last name, lower case; the suffixes this sync adds in Exact ((i), (s), (DO NOT USE)) do not count. */
	@TestVisible
	private static String nameKey(String firstName, String lastName) {
		String last = lastName == null ? '' : lastName;
		for (String suffix : new List<String>{ DO_NOT_USE, SUFFIX_MAIN, SUFFIX_INVOICE, SUFFIX_SHIPPING }) {
			last = last.removeEndIgnoreCase(suffix);
		}
		String key = ((firstName == null ? '' : firstName) + ' ' + last).normalizeSpace().toLowerCase();
		return String.isBlank(key) ? null : key;
	}

	/**
	 * Suffix after the last name in Exact, so contacts with the same name can be told apart on the addresses: the
	 * invoice contact " (i)" when it has the main contact's name but another email address, the shipping contact
	 * " (s)" when it has the name of the main or the invoice contact but another email address. The main contact is
	 * never renamed; a contact that is both invoice and shipping contact gets " (i)". Empty when there is no clash.
	 */
	private static String nameSuffix(Util_FinancialSystemAccount.Ctx ctx, Id contactId) {
		Account acct = ctx.acct;
		Map<Id, Contact> contacts = new Map<Id, Contact>();
		for (AccountContactRelation acr : ctx.acrByContact.values()) {
			contacts.put(acr.ContactId, acr.Contact);
		}
		return Util_FinancialSystemAccount.nameSuffix(contactId, Util_FinancialSystemAccount.exactMainId(acct), Util_FinancialSystemAccount.mainRoleId(acct), acct.Contact_Shipping__c, contacts);
	}

	/** exactMainId = the invoice contact (Exact main, never renamed); mainRoleId = the Main-role contact (" (m)"). */
	@TestVisible
	private static String nameSuffix(Id contactId, Id exactMainId, Id mainRoleId, Id shippingId, Map<Id, Contact> contacts) {
		if (contactId == null || contactId == exactMainId) {
			return '';
		}
		if (contactId == mainRoleId) {
			return Util_FinancialSystemAccount.sameNameOtherEmail(contacts.get(contactId), contacts.get(exactMainId)) ? SUFFIX_MAIN : '';
		}
		if (contactId == shippingId) {
			Boolean clash = Util_FinancialSystemAccount.sameNameOtherEmail(contacts.get(contactId), contacts.get(exactMainId))
				|| (mainRoleId != exactMainId && Util_FinancialSystemAccount.sameNameOtherEmail(contacts.get(contactId), contacts.get(mainRoleId)));
			return clash ? SUFFIX_SHIPPING : '';
		}
		return '';
	}

	private static Boolean sameNameOtherEmail(Contact a, Contact b) {
		if (a == null || b == null) {
			return false;
		}
		String nameA = Util_FinancialSystemAccount.nameKey(a.FirstName, a.LastName);
		String emailA = a.Email == null ? '' : a.Email.trim().toLowerCase();
		String emailB = b.Email == null ? '' : b.Email.trim().toLowerCase();
		return nameA != null && nameA == Util_FinancialSystemAccount.nameKey(b.FirstName, b.LastName) && emailA != emailB;
	}

	/** The relation's contact is the main / invoice / shipping contact of an account that has more than one of them. */
	private static Boolean mayRenameRoleContacts(AccountContactRelation acr) {
		Set<Id> roleContacts = new Set<Id>{ acr.Account.Contact_person__c, acr.Account.Contact_Billing__c, acr.Account.Contact_Shipping__c };
		roleContacts.remove(null);
		return roleContacts.contains(acr.ContactId) && roleContacts.size() > 1;
	}

	private static void retireRemovedContacts(Util_FinancialSystemAccount.Ctx ctx, String division, String guid) {
		String endpoint = String.format(CONTACT_ENDPOINT, new List<String>{ division });
		for (Svc_FinancialSystemContactRemoval.RetireEntry entry : Svc_FinancialSystemContactRemoval.readEntries(ctx.acct.FinancialContactsToRetire__c)) {
			AccountContactRelation acr = new AccountContactRelation();
			acr.Contact = new Contact(FirstName = entry.firstName, MiddleName = entry.middleName, LastName = entry.lastName);
			Util_FinancialSystemAccount.ContactRequest req = new Util_FinancialSystemAccount.ContactRequest(ctx.acct.FinancialIdAccount__c, acr, true, null);
			try {
				Util_FinancialSystem.doRequest(ctx.admin, endpoint + '(guid\'' + entry.id + '\')', null, 'PUT', req.body, guid);
				ctx.result.calls++;
				ctx.retiredIds.add(entry.id);
			} catch (Util_System.FinancialSyncException e) {
				// 403 / 404: Exact does not know the contact any more (deleted / merged in Exact), so there is nothing left to retire.
				// A 403 can also be a real permission problem, so it only counts as gone when it is not among the account's Exact contacts.
				Integer status = Util_FinancialSystem.lastErrorStatus;
				if ((status == 403 || status == 404) && !Util_FinancialSystemAccount.isExactContactOfAccount(ctx, entry.id, division, guid)) {
					ctx.retiredIds.add(entry.id);
					continue;
				}
				ctx.warn('Retiring contact ' + entry.id + ': ' + e.getMessage(), e);
			}
		}
	}

	/** No role left and not the account's main / invoice / shipping contact: the Exact contact is retired. */
	@TestVisible
	private static Boolean isRetired(AccountContactRelation acr, Account acct) {
		return String.isBlank(acr.Roles)
			&& acr.ContactId != acct.Contact_person__c && acr.ContactId != acct.Contact_Billing__c && acr.ContactId != acct.Contact_Shipping__c;
	}

	/**
	 * PUT body + fingerprint of an Exact contact. Active: the plain contact (same fingerprint as before retiring
	 * existed); after a retirement EndDate is cleared and mailing allowed again. Retired: " (DO NOT USE)" after the
	 * last name, email cleared, excluded from mailings, EndDate = today (only when it is retired now, not on a
	 * later change of a retired contact).
	 */
	@TestVisible
	private class ContactRequest {
		@TestVisible
		String fingerprint;
		@TestVisible
		String body;

		@TestVisible
		ContactRequest(String exactAccountId, AccountContactRelation acr, Boolean retired, String previousFingerprint) {
			this(exactAccountId, acr, retired, previousFingerprint, '');
		}

		/** suffix: " (i)" / " (s)" after the last name of an active contact (nameSuffix); a retired contact never has one */
		@TestVisible
		ContactRequest(String exactAccountId, AccountContactRelation acr, Boolean retired, String previousFingerprint, String suffix) {
			Util_FinancialSystemAccount.ExactContact contact = new Util_FinancialSystemAccount.ExactContact(exactAccountId, acr.Contact, retired ? '' : suffix);
			String plain = Util_FinancialSystemAccount.hash(contact);
			Boolean wasRetired = previousFingerprint != null && previousFingerprint.startsWith(STATE_RETIRED);
			if (!retired) {
				this.fingerprint = plain;
				if (!wasRetired) {
					this.body = JSON.serialize(contact);
					return;
				}
				Map<String, Object> restore = (Map<String, Object>) JSON.deserializeUntyped(JSON.serialize(contact));
				restore.put('EndDate', null);
				restore.put('IsMailingExcluded', false);
				this.body = JSON.serialize(restore);
				return;
			}
			this.fingerprint = STATE_RETIRED + plain;
			Map<String, Object> retire = (Map<String, Object>) JSON.deserializeUntyped(JSON.serialize(contact));
			retire.put('LastName', Util_FinancialSystemAccount.exactLastName(acr.Contact?.LastName, DO_NOT_USE));
			retire.put('Email', '');
			retire.put('IsMailingExcluded', true);
			if (!wasRetired) {
				retire.put('EndDate', Datetime.now().formatGmt('yyyy-MM-dd') + 'T00:00:00');
			}
			this.body = JSON.serialize(retire);
		}
	}

	private static String addressId(Account acct, Integer addressType) {
		return addressType == ADDRESS_TYPE_VISIT ? acct.FinancialIdVisitingAddress__c
			: addressType == ADDRESS_TYPE_INVOICE ? acct.FinancialIdInvoiceAddress__c : acct.FinancialIdShippingAddress__c;
	}

	private static void setAddressId(Account acct, Integer addressType, String id) {
		if (addressType == ADDRESS_TYPE_VISIT) {
			acct.FinancialIdVisitingAddress__c = id;
		} else if (addressType == ADDRESS_TYPE_INVOICE) {
			acct.FinancialIdInvoiceAddress__c = id;
		} else {
			acct.FinancialIdShippingAddress__c = id;
		}
	}

	/**
	 * Visit / invoice / delivery address, each the Main address of its type, linked to the contact of its role (visit and
	 * invoice: the Exact main contact; delivery: the shipping contact). The visit address always exists (the establishment
	 * address). Invoice / delivery are created only when needed (a Salesforce address that differs from the establishment
	 * address, or another delivery contact); an Exact address that exists but is not needed is NOT deleted (Exact refuses
	 * when it is in use) but kept up to date as the establishment address + its role contact. A stored id that Exact does
	 * not know any more (403 / 404) is dropped and the Main address of the type is looked up again.
	 */
	private static void syncAddress(Util_FinancialSystemAccount.Ctx ctx, Integer addressType, String division, String guid) {
		Account acct = ctx.acct;
		Boolean isVisit = addressType == ADDRESS_TYPE_VISIT;
		Boolean isInvoice = addressType == ADDRESS_TYPE_INVOICE;
		String existingId = Util_FinancialSystemAccount.addressId(acct, addressType);
		Boolean needed = isVisit || (isInvoice ? Util_FinancialSystemAccount.invoiceAddressDiffers(acct) : Util_FinancialSystemAccount.shippingAddressDiffers(acct));
		String stateKey = isVisit ? STATE_VISIT : isInvoice ? STATE_INVOICE : STATE_SHIPPING;
		if (!needed && String.isBlank(existingId)) {
			// Exact uses the visit address + main contact
			ctx.newState.remove(stateKey);
			return;
		}
		Id contactId = addressType == ADDRESS_TYPE_DELIVERY ? Util_FinancialSystemAccount.shippingContactId(acct) : Util_FinancialSystemAccount.exactMainId(acct);
		String exactContact = Util_FinancialSystemAccount.exactContactId(ctx, contactId);
		if (String.isBlank(exactContact)) {
			exactContact = Util_FinancialSystemAccount.exactContactId(ctx, Util_FinancialSystemAccount.exactMainId(acct));
		}
		Util_FinancialSystemAccount.ExactAddress body = new Util_FinancialSystemAccount.ExactAddress(acct, addressType, exactContact);
		String fingerprint = Util_FinancialSystemAccount.hash(body);
		String endpoint = String.format(ADDRESS_ENDPOINT, new List<String>{ division });
		Boolean searched = false;
		Boolean takenOver = false;

		if (String.isNotBlank(existingId) && fingerprint != ctx.state.get(stateKey)) {
			try {
				Util_FinancialSystem.doRequest(ctx.admin, endpoint + '(guid\'' + existingId + '\')', null, 'PUT', JSON.serialize(body), guid);
				ctx.result.calls++;
				ctx.newState.put(stateKey, fingerprint);
				return;
			} catch (Util_System.FinancialSyncException e) {
				ctx.result.calls++;
				Integer status = Util_FinancialSystem.lastErrorStatus;
				if (status != 403 && status != 404) {
					throw e;
				}
				// 403 / 404: the stored id is stale, unless the Main address of this type is this very id (a real permission problem)
				String found = Util_FinancialSystemAccount.findMainAddress(ctx, endpoint, addressType, guid);
				searched = true;
				if (found == existingId) {
					throw e;
				}
				existingId = found;
				takenOver = String.isNotBlank(found);
				Util_FinancialSystemAccount.setAddressId(acct, addressType, found);
				ctx.accountDirty = true;
				ctx.newState.remove(stateKey);
			}
		} else if (String.isNotBlank(existingId)) {
			ctx.newState.put(stateKey, fingerprint);
			return;
		}

		if (String.isBlank(existingId) && !searched && (isVisit || !ctx.isNewExactAccount)) {
			// take over the existing Main address of this type (made by Exact itself or the legacy sync) instead of adding one
			existingId = Util_FinancialSystemAccount.findMainAddress(ctx, endpoint, addressType, guid);
			if (String.isNotBlank(existingId)) {
				takenOver = true;
				Util_FinancialSystemAccount.setAddressId(acct, addressType, existingId);
				ctx.accountDirty = true;
			}
		}
		if (String.isBlank(existingId)) {
			if (!needed) {
				ctx.newState.remove(stateKey);
				return;
			}
			String response = Util_FinancialSystem.doRequest(ctx.admin, endpoint, null, 'POST', JSON.serialize(body), guid);
			ctx.result.calls++;
			Util_FinancialSystemAccount.ExactAddress created = (Util_FinancialSystemAccount.ExactAddress) JSON.deserialize(response, Util_FinancialSystemAccount.ExactAddress.class);
			Util_FinancialSystemAccount.setAddressId(acct, addressType, created.ID);
			ctx.accountDirty = true;
		} else if (takenOver || fingerprint != ctx.state.get(stateKey)) {
			Util_FinancialSystem.doRequest(ctx.admin, endpoint + '(guid\'' + existingId + '\')', null, 'PUT', JSON.serialize(body), guid);
			ctx.result.calls++;
		}
		ctx.newState.put(stateKey, fingerprint);
	}

	/** Id of the Exact account's Main address of this type, or null. */
	private static String findMainAddress(Util_FinancialSystemAccount.Ctx ctx, String endpoint, Integer addressType, String guid) {
		Map<String, String> params = new Map<String, String>{
			'$select' => 'ID',
			'$filter' => 'Account eq guid\'' + ctx.acct.FinancialIdAccount__c + '\' and Type eq ' + addressType + ' and Main eq true'
		};
		String response = Util_FinancialSystem.doRequest(ctx.admin, endpoint, params, 'GET', null, guid);
		ctx.result.calls++;
		Util_FinancialSystemAccount.ExactAddresses found = (Util_FinancialSystemAccount.ExactAddresses) JSON.deserialize(response, Util_FinancialSystemAccount.ExactAddresses.class);
		return found != null && found.results != null && !found.results.isEmpty() ? found.results[0].ID : null;
	}

	private static void syncBank(Util_FinancialSystemAccount.Ctx ctx, String division, String guid) {
		Account acct = ctx.acct;
		Util_FinancialSystemAccount.ExactBankAccount body = new Util_FinancialSystemAccount.ExactBankAccount(acct);
		String fingerprint = Util_FinancialSystemAccount.hash(body);
		String endpoint = String.format(BANK_ACCOUNT_ENDPOINT, new List<String>{ division });
		String previousBankId = acct.FinancialIdBankAccount__c;
		String previousMandateId = acct.FinancialIdBankMandate__c;
		Boolean bankChanged = String.isBlank(previousBankId) || fingerprint != ctx.state.get(STATE_BANK);
		// a real change of the bank details since this sync last sent them (IBAN or holder name): the old mandate cannot be
		// used any more (deleted, else cancelled) and a new one is created. Not on the first sync of an account (no bank
		// fingerprint yet): then the existing bank account and mandate in Exact are taken over (user 2026-10-15)
		Boolean realChange = ctx.state.containsKey(STATE_BANK) && fingerprint != ctx.state.get(STATE_BANK);

		if (bankChanged) {
			String bankId;
			Boolean resetMandate = false;
			String response;
			if (ctx.isNewExactAccount) {
				response = Util_FinancialSystem.doRequest(ctx.admin, endpoint, null, 'POST', JSON.serialize(body), guid);
				ctx.result.calls++;
				if (response != '500') {
					bankId = ((Util_FinancialSystemAccount.ExactBankAccount) JSON.deserialize(response, Util_FinancialSystemAccount.ExactBankAccount.class)).ID;
					resetMandate = true;
				}
			}
			if (bankId == null) {
				// an Exact bank account number cannot be changed: look it up for this account, else create it
				Map<String, String> params = new Map<String, String>{
					'$select' => 'ID,BICCode,BankAccountHolderName,Main,BankAccount',
					'$filter' => 'Account eq guid\'' + acct.FinancialIdAccount__c + '\' and BankAccount eq \'' + body.BankAccount + '\''
				};
				response = Util_FinancialSystem.doRequest(ctx.admin, endpoint, params, 'GET', null, guid);
				ctx.result.calls++;
				Util_FinancialSystemAccount.ExactBankAccounts found = (Util_FinancialSystemAccount.ExactBankAccounts) JSON.deserialize(response, Util_FinancialSystemAccount.ExactBankAccounts.class);
				if (found != null && found.results != null && !found.results.isEmpty()) {
					Util_FinancialSystemAccount.ExactBankAccount existing = found.results[0];
					bankId = existing.ID;
					if (existing.Main != true || (String.isNotBlank(acct.Bank_Account__c) && existing.BankAccountHolderName != acct.Bank_Account__c)) {
						Util_FinancialSystem.doRequest(ctx.admin, endpoint + '(guid\'' + bankId + '\')', null, 'PUT', JSON.serialize(body), guid);
						ctx.result.calls++;
						resetMandate = existing.Main != true;
					}
					resetMandate |= realChange;
				} else {
					response = Util_FinancialSystem.doRequest(ctx.admin, endpoint, null, 'POST', JSON.serialize(body), guid);
					ctx.result.calls++;
					if (response == '500') {
						throw new Util_System.FinancialSyncException('The bank account (' + acct.Bank_Account_Number__c + ') is not accepted by the financial system, please check!');
					}
					bankId = ((Util_FinancialSystemAccount.ExactBankAccount) JSON.deserialize(response, Util_FinancialSystemAccount.ExactBankAccount.class)).ID;
					resetMandate = true;
				}
			}
			if (realChange && String.isNotBlank(previousMandateId)) {
				Util_FinancialSystemAccount.retireMandate(ctx, previousMandateId, division, guid);
			}
			if (realChange && String.isNotBlank(previousBankId) && bankId != previousBankId) {
				// an Exact bank account number cannot be changed: the old bank account goes when Exact allows it
				Util_FinancialSystemAccount.deleteBankAccount(ctx, previousBankId, endpoint, guid);
			}
			if (bankId != previousBankId || resetMandate) {
				// a new / re-activated bank account needs a new mandate
				acct.FinancialIdBankAccount__c = bankId;
				acct.FinancialIdBankMandate__c = null;
				ctx.accountDirty = true;
			}
			ctx.newState.put(STATE_BANK, fingerprint);
		}

		// mandate: for a new / changed bank account, when the payment method needs one. An existing (not cancelled)
		// mandate of that bank account in Exact is reused: most accounts synced by the legacy code have a bank account
		// and mandate in Exact but no ids on the Account, and a second mandate gets a new mandate reference
		if (String.isBlank(acct.FinancialIdBankMandate__c) && String.isNotBlank(acct.FinancialIdBankAccount__c)
				&& Util_FinancialSystemAccount.requiresBankDetails(acct)) {
			String mandateEndpoint = String.format(MANDATE_ENDPOINT, new List<String>{ division });
			// after a real change of the bank details a new mandate is always created
			String existingId = realChange ? null : Util_FinancialSystemAccount.findMandate(ctx, mandateEndpoint, guid);
			if (existingId != null) {
				acct.FinancialIdBankMandate__c = existingId;
			} else {
				Util_FinancialSystemAccount.ExactMandate mandate = new Util_FinancialSystemAccount.ExactMandate(acct);
				String response = Util_FinancialSystem.doRequest(ctx.admin, mandateEndpoint, null, 'POST', JSON.serialize(mandate), guid);
				ctx.result.calls++;
				Util_FinancialSystemAccount.ExactMandate created = (Util_FinancialSystemAccount.ExactMandate) JSON.deserialize(response, Util_FinancialSystemAccount.ExactMandate.class);
				acct.FinancialIdBankMandate__c = created?.ID;
			}
			ctx.accountDirty = true;
		}
	}

	/** Fingerprint of the bank details as the sync stores it (tests set up a previous sync with it). */
	@TestVisible
	private static String bankFingerprint(Account acct) {
		return Util_FinancialSystemAccount.hash(new Util_FinancialSystemAccount.ExactBankAccount(acct));
	}

	/** Removes a mandate that can no longer be used: DELETE, else (already used for a collection) cancelled. */
	private static void retireMandate(Util_FinancialSystemAccount.Ctx ctx, String mandateId, String division, String guid) {
		String endpoint = String.format(MANDATE_ENDPOINT, new List<String>{ division }) + '(guid\'' + mandateId + '\')';
		try {
			Util_FinancialSystem.doRequest(ctx.admin, endpoint, null, 'DELETE', null, guid);
			ctx.result.calls++;
		} catch (Util_System.FinancialSyncException e) {
			ctx.result.calls++;
			try {
				Util_FinancialSystem.doRequest(ctx.admin, endpoint, null, 'PUT',
					JSON.serialize(new Map<String, Object>{ 'CancellationDate' => Util_System.formatDate(Date.today(), 'yyyy-MM-dd') }), guid);
				ctx.result.calls++;
			} catch (Util_System.FinancialSyncException e2) {
				ctx.result.calls++;
				ctx.warn('Old mandate ' + mandateId + ' could not be deleted or cancelled: ' + e2.getMessage(), e2);
			}
		}
	}

	/** Best effort: Exact refuses to delete a bank account that is in use; it then stays (not Main any more). */
	private static void deleteBankAccount(Util_FinancialSystemAccount.Ctx ctx, String bankId, String endpoint, String guid) {
		try {
			Util_FinancialSystem.doRequest(ctx.admin, endpoint + '(guid\'' + bankId + '\')', null, 'DELETE', null, guid);
		} catch (Util_System.FinancialSyncException e) {
			// in use (collections / payments): kept
		}
		ctx.result.calls++;
	}

	/** The id of a mandate in Exact for the account's bank account that is not cancelled (Main first), or null. */
	@TestVisible
	private static String findMandate(Util_FinancialSystemAccount.Ctx ctx, String endpoint, String guid) {
		Map<String, String> params = new Map<String, String>{
			'$select' => 'ID,Main,CancellationDate',
			'$filter' => 'Account eq guid\'' + ctx.acct.FinancialIdAccount__c + '\' and BankAccount eq guid\'' + ctx.acct.FinancialIdBankAccount__c + '\''
		};
		String response = Util_FinancialSystem.doRequest(ctx.admin, endpoint, params, 'GET', null, guid);
		ctx.result.calls++;
		// untyped: Exact returns Main of a mandate as 1 / 0, not as a boolean (acc 2026-10-15)
		Object d = String.isBlank(response) ? null : JSON.deserializeUntyped(response);
		List<Object> rows = d instanceof Map<String, Object> && ((Map<String, Object>) d).get('results') instanceof List<Object>
			? (List<Object>) ((Map<String, Object>) d).get('results') : new List<Object>();
		String fallback;
		for (Object o : rows) {
			Map<String, Object> m = (Map<String, Object>) o;
			String id = (String) m.get('ID');
			if (String.isBlank(id) || m.get('CancellationDate') != null) {
				continue;
			}
			Object main = m.get('Main');
			if (main == true || main == 1) {
				return id;
			}
			fallback = fallback == null ? id : fallback;
		}
		return fallback;
	}

	// ---------------------------------------------------------------- DML phase

	/**
	 * A relation as the sync saves it: only the fields the sync owns. The queried record also carries Roles etc. as
	 * they were when the sync started; saving it whole after the callouts would undo a role change made meanwhile
	 * (seen in acc 2026-10-15: an UpsertAccount call 12 s earlier was reverted).
	 */
	@TestVisible
	private static AccountContactRelation syncOwnedFields(AccountContactRelation acr) {
		AccountContactRelation upd = new AccountContactRelation(Id = acr.Id);
		Map<String, Object> populated = acr.getPopulatedFieldsAsMap();
		for (String field : new List<String>{ 'FinancialIdContact__c', 'Sync_To_Financial_System__c', 'FinancialSystemLastSyncDate__c' }) {
			if (populated.containsKey(field)) {
				upd.put(field, populated.get(field));
			}
		}
		return upd;
	}

	private static void save(List<Util_FinancialSystemAccount.Ctx> contexts) {
		List<Account> accounts = new List<Account>();
		List<AccountContactRelation> acrs = new List<AccountContactRelation>();
		List<Event_Log__c> logs = new List<Event_Log__c>();
		Set<String> namedCredentials = new Set<String>();
		List<Svc_FinancialSystemSyncAlert.Alert> alerts = new List<Svc_FinancialSystemSyncAlert.Alert>();
		final String restart = 'Correct the account (or its contacts), then use "Sync to Exact (new)" on the account. '
			+ 'A change to the account data restarts the sync automatically.';
		Map<Id, Event_Log__c> logByAccount = new Map<Id, Event_Log__c>();

		for (Util_FinancialSystemAccount.Ctx ctx : contexts) {
			Account acct = ctx.acct;
			Account upd = new Account(Id = acct.Id);
			logByAccount.put(acct.Id, ctx.log);
			if (ctx.admin != null) {
				namedCredentials.add(Util_FinancialSystem.namedCredential(ctx.admin, Util_FinancialSystem.CredentialPurpose.SYNC));
			}
			// ids / debtor number / matching bookkeeping found during the callouts
			upd.FinancialIdAccount__c = acct.FinancialIdAccount__c;
			upd.FinancialDebtorNumber__c = acct.FinancialDebtorNumber__c;
			upd.FinancialIdVisitingAddress__c = acct.FinancialIdVisitingAddress__c;
			upd.FinancialIdInvoiceAddress__c = acct.FinancialIdInvoiceAddress__c;
			upd.FinancialIdShippingAddress__c = acct.FinancialIdShippingAddress__c;
			upd.FinancialIdBankAccount__c = acct.FinancialIdBankAccount__c;
			upd.FinancialIdBankMandate__c = acct.FinancialIdBankMandate__c;
			upd.FinancialDebtorCheck__c = acct.FinancialDebtorCheck__c;
			upd.FinancialReplaceDebtorNumber__c = acct.FinancialReplaceDebtorNumber__c;
			upd.FinancialNumberOfDebtors__c = acct.FinancialNumberOfDebtors__c;

			if (ctx.result.postponed && !ctx.failed) {
				// nothing failed: try again in a next run, no attempt counted
			} else if (ctx.failed || !ctx.warnings.isEmpty()) {
				Integer attempts = (acct.FinancialSyncAttempts__c == null ? 0 : acct.FinancialSyncAttempts__c.intValue()) + 1;
				upd.FinancialSyncAttempts__c = attempts;
				upd.FinancialSyncNextAttempt__c = Util_FinancialSystem.nextAttempt(attempts);
				upd.FinancialSyncLastError__c = String.join(ctx.result.messages, ' | ').left(255);
				upd.SyncToFinancialSystem__c = true;
				// rbb_Account re-flagged a blocked account (attempts reset to 0) after a data change: a fresh start
				Boolean reflagged = acct.FinancialSyncAttempts__c == null || acct.FinancialSyncAttempts__c == 0;
				Boolean wasBlocked = acct.FinancialSyncBlocked__c == true && !reflagged;
				Integer hard = reflagged || acct.FinancialSyncHardFailures__c == null ? 0 : acct.FinancialSyncHardFailures__c.intValue();
				// only DATA (hard) problems count: a technical failure never blocks or alerts, it is retried until it works
				String hardMessage = Svc_FinancialSystemSyncAlert.hardFailure(ctx.issues);
				if (hardMessage != null) {
					hard++;
				}
				upd.FinancialSyncHardFailures__c = hard;
				upd.FinancialSyncBlocked__c = hard >= Svc_FinancialSystemSyncAlert.HARD_FAILURE_LIMIT;
				if (!ctx.failed) {
					// only soft warnings (e.g. bank details): the account itself is in Exact, so orders / invoices need not
					// wait for it any longer; the warnings are retried through SyncToFinancialSystem__c
					upd.FinancialSyncForce__c = false;
				}
				if (upd.FinancialSyncBlocked__c && !wasBlocked && hardMessage != null) {
					alerts.add(Svc_FinancialSystemSyncAlert.blocked(acct.Id, acct.Id, acct.OwnerId, acct.Reseller_Name__c, acct.Name,
						hardMessage, restart));
				}
			} else {
				ctx.result.success = true;
				upd.SyncToFinancialSystem__c = false;
				// contact changes are handled with the account: no relation of it stays flagged
				for (AccountContactRelation acr : ctx.acrByContact.values()) {
					if (acr.Sync_To_Financial_System__c == true) {
						acr.Sync_To_Financial_System__c = false;
						ctx.acrsToUpdate.put(acr.Id, acr);
					}
				}
				upd.FinancialSyncAttempts__c = 0;
				upd.FinancialSyncNextAttempt__c = null;
				upd.FinancialSyncLastError__c = null;
				upd.FinancialSyncHardFailures__c = 0;
				upd.FinancialSyncBlocked__c = false;
				// in sync with Exact now: no forced push before the next order / invoice
				upd.FinancialSyncForce__c = false;
				upd.FinancialSystemLastSyncDate__c = System.now();
				ctx.log.Integration_Status__c = Util_Event.LogEventStatus.PROCESSED.name();
			}
			upd.FinancialSyncState__c = JSON.serialize(ctx.newState);
			if (ctx.failed) {
				ctx.log.Integration_Status__c = Util_Event.LogEventStatus.PROCESSED.name();
			}
			ctx.log.extId__c = acct.FinancialIdAccount__c;
			ctx.log.Message__c = (ctx.log.Message__c + 'Calls: ' + ctx.result.calls).left(131072);
			accounts.add(upd);
			for (AccountContactRelation acr : ctx.acrsToUpdate.values()) {
				acrs.add(Util_FinancialSystemAccount.syncOwnedFields(acr));
			}
			logs.add(ctx.log);
		}

		Map<Id, Set<String>> retiredByAccount = new Map<Id, Set<String>>();
		for (Util_FinancialSystemAccount.Ctx ctx : contexts) {
			if (!ctx.retiredIds.isEmpty()) {
				retiredByAccount.put(ctx.acct.Id, ctx.retiredIds);
			}
		}
		if (!retiredByAccount.isEmpty()) {
			Map<Id, Account> current = new Map<Id, Account>([
				SELECT Id, FinancialContactsToRetire__c FROM Account WHERE Id IN :retiredByAccount.keySet() WITH SYSTEM_MODE
			]);
			for (Account upd : accounts) {
				if (!retiredByAccount.containsKey(upd.Id)) {
					continue;
				}
				List<Svc_FinancialSystemContactRemoval.RetireEntry> remaining = new List<Svc_FinancialSystemContactRemoval.RetireEntry>();
				for (Svc_FinancialSystemContactRemoval.RetireEntry e : Svc_FinancialSystemContactRemoval.readEntries(current.get(upd.Id)?.FinancialContactsToRetire__c)) {
					if (!retiredByAccount.get(upd.Id).contains(e.id)) {
						remaining.add(e);
					}
				}
				upd.FinancialContactsToRetire__c = remaining.isEmpty() ? null : JSON.serialize(remaining);
			}
		}

		List<Database.SaveResult> srs = Database.update(accounts, false, AccessLevel.SYSTEM_MODE);
		for (Integer i = 0; i < srs.size(); i++) {
			if (!srs[i].isSuccess()) {
				Util_FinancialSystemAccount.Ctx ctx = contexts[i];
				ctx.result.success = false;
				String msg = 'Saving the account failed: ' + srs[i].getErrors()[0].getMessage();
				ctx.result.messages.add(msg);
				ctx.log.Result_Status__c = Util_Event.LogResultStatus.ERROR.name();
				ctx.log.Message__c += '\n' + msg;
			}
		}
		if (!acrs.isEmpty()) {
			Database.update(acrs, false, AccessLevel.SYSTEM_MODE);
		}
		Util_FinancialSystem.saveLimits();
		// alerts only after the Exact ids are saved: a failing alert never costs a sync result
		Map<Id, String> alerted = Svc_FinancialSystemSyncAlert.send(alerts);
		for (Id accountId : alerted.keySet()) {
			Event_Log__c log = logByAccount.get(accountId);
			log.Message__c = (log.Message__c + '\n' + alerted.get(accountId)).left(131072);
		}
		Util_FinancialSystem.saveLogs(logs, namedCredentials, null);
	}

	// ---------------------------------------------------------------- fingerprints

	@TestVisible
	private static Map<String, String> readState(String raw) {
		Map<String, String> state = new Map<String, String>();
		if (String.isBlank(raw)) {
			return state;
		}
		try {
			Map<String, Object> parsed = (Map<String, Object>) JSON.deserializeUntyped(raw);
			for (String key : parsed.keySet()) {
				state.put(key, String.valueOf(parsed.get(key)));
			}
		} catch (Exception e) {
			// unreadable state: everything is sent again
		}
		return state;
	}

	@TestVisible
	/** The account body as JSON; AccountManager is always sent (null when the Business Entity has none, which clears it in Exact), MainContact left out when asked. */
	private static String accountPayload(Util_FinancialSystemAccount.ExactAccount body, Boolean withoutMainContact) {
		Map<String, Object> payload = (Map<String, Object>) JSON.deserializeUntyped(JSON.serialize(body));
		if (withoutMainContact) {
			payload.remove('MainContact');
		}
		for (String key : new List<String>{ 'AddressLine1', 'Postcode', 'City', 'Country' }) {
			if (payload.get(key) == null) {
				payload.remove(key); // never send (= clear) an address the body does not carry
			}
		}
		return JSON.serialize(payload);
	}

	private static String hash(Object payload) {
		Blob digest = Crypto.generateDigest('SHA-256', Blob.valueOf(JSON.serialize(payload)));
		return EncodingUtil.convertToHex(digest).left(24);
	}

	// ---------------------------------------------------------------- Exact payloads

	@TestVisible
	private class ExactAccount {
		String Code;
		String Name;
		String AddressLine1;
		String Postcode;
		String City;
		String Country;
		String Phone;
		String Email;
		String ChamberOfCommerce;
		String VATNumber;
		String SearchCode;
		String Status;
		String PaymentConditionSales;
		String Classification1;
		String Classification2;
		String Classification3;
		String MainContact;
		String AccountManager; // default account manager of the Business Entity; null (sent as null) when none

		ExactAccount(Account acct, String mainContact) {
			this(acct, mainContact, false);
		}

		/** withAddress: only on the POST of a new Exact account; a PUT never sends the address (the address step does). */
		ExactAccount(Account acct, String mainContact, Boolean withAddress) {
			this.Code = String.isBlank(acct.FinancialDebtorNumber__c) ? null : acct.FinancialDebtorNumber__c;
			this.Name = acct.Exact_Account_Name__c;
			if (withAddress) {
				this.AddressLine1 = acct.BillingStreet; // establishment / billing address = main (visit) address
				this.Postcode = acct.BillingPostalCode;
				this.City = acct.BillingCity;
				this.Country = acct.BillingCountryCode;
			}
			this.Phone = acct.Billing_Phone__c;
			this.Email = acct.Billing_Email__c;
			this.ChamberOfCommerce = (acct.CoC_Number__c != '-') ? acct.CoC_Number__c : '';
			this.VATNumber = (acct.VAT_Number__c != '-') ? acct.VAT_Number__c : '';
			this.SearchCode = String.isBlank(acct.FinancialDebtorNumberPrevious__c) ? null : acct.FinancialDebtorNumberPrevious__c;
			this.Status = 'C'; // customer
			this.PaymentConditionSales = acct.Payment_Method_Contracts__c;
			this.MainContact = String.isBlank(mainContact) ? null : mainContact;
			try {
				Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller(String.isBlank(acct.Reseller_Name__c) ? '1' : acct.Reseller_Name__c);
				String manager = Util_FinancialSystem.getEntity(admin.Reseller__c)?.FinSysAccountManagerDefault__c;
				this.AccountManager = String.isBlank(manager) ? null : manager.trim();
				this.Classification1 = Util_FinancialSystem.getExactRelationId(admin.Id, 'C1', acct.FinancialAccountClassification1__c);
				this.Classification2 = Util_FinancialSystem.getExactRelationId(admin.Id, 'C2', acct.FinancialAccountClassification2__c);
				this.Classification3 = Util_FinancialSystem.getExactRelationId(admin.Id, 'C3', acct.FinancialAccountClassification3__c);
			} catch (Exception e) {
				// classifications are optional
			}
		}
	}

	private class ExactGetAccount {
		String ID;
		String Code;
		String Name;
		String MainContact;
	}

	private class ExactGetAccounts {
		List<Util_FinancialSystemAccount.ExactGetAccount> results;
	}

	private class ExactAddresses {
		List<Util_FinancialSystemAccount.ExactAddress> results;
	}

	@TestVisible
	private class ExactAddress {
		String ID;
		String Account;
		String AddressLine1;
		String Postcode;
		String City;
		String Country;
		String Contact;
		Integer Type; // Visit=1, Postal=2, Invoice=3, Delivery=4
		Boolean Main;

		ExactAddress(Account acct, Integer addressType, String exactContact) {
			Boolean isInvoice = addressType == ADDRESS_TYPE_INVOICE;
			// invoice / shipping address when supplied, otherwise the establishment address
			Boolean own = addressType == ADDRESS_TYPE_VISIT ? false : isInvoice ? Util_FinancialSystemAccount.hasInvoiceAddress(acct) : Util_FinancialSystemAccount.hasShippingAddress(acct);
			this.Account = acct.FinancialIdAccount__c;
			if (!own) {
				this.AddressLine1 = acct.BillingStreet;
				this.Postcode = acct.BillingPostalCode;
				this.City = acct.BillingCity;
				this.Country = acct.BillingCountryCode;
			} else if (isInvoice) {
				this.AddressLine1 = acct.InvoiceAddress__Street__s;
				this.Postcode = acct.InvoiceAddress__PostalCode__s;
				this.City = acct.InvoiceAddress__City__s;
				this.Country = acct.InvoiceAddress__CountryCode__s;
			} else {
				this.AddressLine1 = acct.ShippingStreet;
				this.Postcode = acct.ShippingPostalCode;
				this.City = acct.ShippingCity;
				this.Country = acct.ShippingCountryCode;
			}
			this.Contact = String.isBlank(exactContact) ? null : exactContact;
			this.Type = addressType;
			this.Main = true; // the Salesforce invoice / shipping address is the default of its type
		}
	}

	private class ExactContacts {
		List<Util_FinancialSystemAccount.ExactContact> results;
	}

	private class ExactBankAccounts {
		List<Util_FinancialSystemAccount.ExactBankAccount> results;
	}

	@TestVisible
	private class ExactBankAccount {
		String ID;
		String Account;
		String BankAccount;
		String BankAccountHolderName;
		Boolean Main;

		ExactBankAccount(Account acct) {
			this.Account = acct.FinancialIdAccount__c;
			this.BankAccount = acct.Bank_Account_Number__c;
			this.BankAccountHolderName = acct.Bank_Account__c;
			this.Main = true; // the Salesforce bank account is always the main bank account
		}
	}

	private class ExactMandate {
		String ID;
		String Account;
		String BankAccount;
		Boolean Main;
		Date SignatureDate;
		Boolean FirstSend;
		Integer Type;
		Integer PaymentType;

		ExactMandate(Account acct) {
			this.Account = acct.FinancialIdAccount__c;
			this.BankAccount = acct.FinancialIdBankAccount__c;
			this.Main = true;
			this.SignatureDate = Date.today();
			this.FirstSend = true;
			this.Type = 0; // core
			this.PaymentType = 1; // recurring
		}
	}

	@TestVisible
	private class ExactContact {
		String ID;
		String Account;
		String FirstName;
		String MiddleName;
		String LastName;
		String Email;
		String Phone;

		@TestVisible
		ExactContact(String exactAccountId, Contact con) {
			this(exactAccountId, con, '');
		}

		@TestVisible
		ExactContact(String exactAccountId, Contact con, String suffix) {
			this.Account = exactAccountId;
			this.FirstName = con?.FirstName?.left(EXACT_FIRSTNAME_MAX);
			this.MiddleName = con?.MiddleName?.left(EXACT_MIDDLENAME_MAX);
			this.LastName = String.isEmpty(suffix) ? con?.LastName?.left(EXACT_LASTNAME_MAX) : Util_FinancialSystemAccount.exactLastName(con?.LastName, suffix);
			this.Email = con?.Email;
			this.Phone = con?.Phone;
		}
	}
}
