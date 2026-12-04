/**
 * Live open items (openstaande posten) of an account in the financial system (Exact Online), read on demand so that
 * Salesforce users can see whether a customer has outstanding invoices without an Exact login / licence.
 * Credential: Util_FinancialSystem.CredentialPurpose.READ = Business_Entities__c.FinSys_RO__c when filled, else the TM credential.
 * Nothing is stored. Endpoint: read/financial/ReceivablesList filtered on AccountId = Account.FinancialIdAccount__c.
 */
public without sharing class Util_FinancialSystemReceivables {
	private static final String RECEIVABLES_ENDPOINT = 'api/v1/{0}/read/financial/ReceivablesList';
	/** Open items shown at most (Exact pages at 60; a next page means more exist) */
	public static final Integer MAX_ITEMS = 60;

	public class Item implements Comparable {
		@AuraEnabled public String invoiceNumber;
		@AuraEnabled public String entryNumber;
		@AuraEnabled public String description;
		@AuraEnabled public String yourRef;
		@AuraEnabled public Date invoiceDate;
		@AuraEnabled public Date dueDate;
		@AuraEnabled public Decimal amount;
		@AuraEnabled public String currencyCode;
		@AuraEnabled public Integer daysOverdue;

		/** oldest due date first (most urgent on top); items without a due date last */
		public Integer compareTo(Object other) {
			Item o = (Item) other;
			if (this.dueDate == o.dueDate) {
				return 0;
			}
			if (this.dueDate == null) {
				return 1;
			}
			if (o.dueDate == null) {
				return -1;
			}
			return this.dueDate < o.dueDate ? -1 : 1;
		}
	}

	public class OpenItems {
		/** OK, NOT_LINKED (account not in the financial system), NOT_CONFIGURED (no credential / sync not allowed), ERROR */
		@AuraEnabled public String status;
		@AuraEnabled public String message;
		@AuraEnabled public String accountName;
		@AuraEnabled public Integer count = 0;
		@AuraEnabled public Integer overdueCount = 0;
		@AuraEnabled public Integer oldestOverdueDays = 0;
		@AuraEnabled public Decimal total = 0;
		@AuraEnabled public String currencyCode;
		@AuraEnabled public Boolean truncated = false;
		@AuraEnabled public String exactUrl;
		@AuraEnabled public Datetime fetchedAt;
		@AuraEnabled public List<Item> items = new List<Item>();
	}

	/**
	 * Open items of an account. Never throws for expected situations: the status says what happened.
	 */
	public static OpenItems getOpenItems(Id accountId) {
		OpenItems res = new OpenItems();
		res.fetchedAt = System.now();
		Account acct = [
			SELECT Id, Name, Reseller_Name__c, FinancialIdAccount__c
			FROM Account WHERE Id = :accountId WITH SYSTEM_MODE LIMIT 1
		];
		res.accountName = acct.Name;
		if (String.isBlank(acct.FinancialIdAccount__c)) {
			res.status = 'NOT_LINKED';
			res.message = 'This account is not in the financial system yet, so there are no open items.';
			return res;
		}
		Subscription25__Administration__c admin = Util_FinancialSystem.getAdministrationForReseller(acct.Reseller_Name__c);
		if (admin == null || !Util_FinancialSystem.isSyncEnabled(admin, Util_FinancialSystem.CredentialPurpose.READ)) {
			res.status = 'NOT_CONFIGURED';
			res.message = 'The financial system cannot be read for this account (administration inactive, no credential, or not allowed from this org).';
			return res;
		}
		String division = admin.Subscription25__Twinfield_Company_Code__c?.trim();
		try {
			String payload = Util_FinancialSystem.doRequest(admin, Util_FinancialSystem.CredentialPurpose.READ,
				String.format(RECEIVABLES_ENDPOINT, new List<String>{ division }),
				new Map<String, String>{ '$filter' => 'AccountId eq guid\'' + acct.FinancialIdAccount__c + '\'' }, 'GET', null, null);
			Util_FinancialSystemReceivables.parse(payload, res);
			res.status = 'OK';
			res.exactUrl = Util_FinancialSystemReceivables.exactUrl(admin, acct.FinancialIdAccount__c, division);
		} catch (Util_FinancialSystem.RateLimitException e) {
			res.status = 'ERROR';
			res.message = 'The financial system is busy right now (rate limit). Try again in a minute.';
		} catch (Util_System.FinancialSyncException e) {
			res.status = 'ERROR';
			res.message = Util_FinancialSystemReceivables.friendly(e.getMessage());
		}
		return res;
	}

	@TestVisible
	private static String friendly(String msg) {
		String m = msg == null ? '' : msg;
		if (m.contains('401') || m.contains('403') || m.containsIgnoreCase('forbidden') || m.containsIgnoreCase('unauthorized')) {
			return 'The financial system refused the request (no read access to the open items). Ask an administrator. (' + m.left(120) + ')';
		}
		return 'Could not read the open items from the financial system: ' + m.left(200);
	}

	private static String exactUrl(Subscription25__Administration__c admin, String exactAccountId, String division) {
		String base = [SELECT Administration_URL__c FROM Subscription25__Administration__c WHERE Id = :admin.Id WITH SYSTEM_MODE].Administration_URL__c;
		if (String.isBlank(base) || String.isBlank(division)) {
			return null;
		}
		return base + '/docs/CRMAccountCard.aspx?BCAction=1&AccountID={' + exactAccountId.trim() + '}&_Division_=' + division;
	}

	/** Fills the result from the serialized "d" payload: {"results":[...],"__next":...} or a plain list. Missing fields stay null. */
	@TestVisible
	private static void parse(String payload, OpenItems res) {
		if (String.isBlank(payload)) {
			return;
		}
		Object parsed = JSON.deserializeUntyped(payload);
		List<Object> rows = new List<Object>();
		if (parsed instanceof Map<String, Object>) {
			Map<String, Object> d = (Map<String, Object>) parsed;
			if (d.get('results') instanceof List<Object>) {
				rows = (List<Object>) d.get('results');
			}
			res.truncated = d.get('__next') != null;
		} else if (parsed instanceof List<Object>) {
			// what Exact returns through doRequest (the paging link is stripped): a full page means there may be more
			rows = (List<Object>) parsed;
			res.truncated = rows.size() >= MAX_ITEMS;
		}
		Date today = System.today();
		for (Object o : rows) {
			Map<String, Object> r = (Map<String, Object>) o;
			Item it = new Item();
			it.invoiceNumber = Util_FinancialSystemReceivables.str(r.get('InvoiceNumber'));
			it.entryNumber = Util_FinancialSystemReceivables.str(r.get('EntryNumber'));
			it.description = Util_FinancialSystemReceivables.str(r.get('Description'));
			it.yourRef = Util_FinancialSystemReceivables.str(r.get('YourRef'));
			it.invoiceDate = Util_FinancialSystemReceivables.exactDate(r.get('InvoiceDate'));
			it.dueDate = Util_FinancialSystemReceivables.exactDate(r.get('DueDate'));
			it.amount = r.get('Amount') == null ? null : Decimal.valueOf(String.valueOf(r.get('Amount'))).setScale(2);
			it.currencyCode = Util_FinancialSystemReceivables.str(r.get('CurrencyCode'));
			it.daysOverdue = (it.dueDate != null && it.dueDate < today) ? it.dueDate.daysBetween(today) : 0;
			res.items.add(it);
			res.count++;
			res.total += it.amount == null ? 0 : it.amount;
			if (res.currencyCode == null) {
				res.currencyCode = it.currencyCode;
			}
			if (it.daysOverdue > 0) {
				res.overdueCount++;
				res.oldestOverdueDays = Math.max(res.oldestOverdueDays, it.daysOverdue);
			}
		}
		res.total = res.total.setScale(2);
		res.items.sort();
	}

	private static String str(Object o) {
		return o == null ? null : String.valueOf(o);
	}

	/** Exact verbose dates: /Date(1700000000000)/ (milliseconds since 1970, UTC); also accepts an ISO date. */
	@TestVisible
	private static Date exactDate(Object o) {
		if (o == null) {
			return null;
		}
		String s = String.valueOf(o);
		Matcher m = Pattern.compile('/Date\\((-?\\d+)').matcher(s);
		if (m.find()) {
			return Datetime.newInstance(Long.valueOf(m.group(1))).dateGmt();
		}
		try {
			return Date.valueOf(s.left(10));
		} catch (Exception e) {
			return null;
		}
	}
}
