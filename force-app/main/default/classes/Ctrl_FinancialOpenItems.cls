/**
 * Aura/LWC entry point of the open items card (financialOpenItems). Only users with the custom permission
 * cp_miFinancialOpenItems (ps_miFinancialOpenItems) may read; the callout itself runs in system mode on the
 * integration credential, so these users need no login or licence in the financial system.
 */
public with sharing class Ctrl_FinancialOpenItems {
	public static final String PERMISSION = 'cp_miFinancialOpenItems';

	@AuraEnabled(cacheable=true)
	public static Boolean hasAccess() {
		return FeatureManagement.checkPermission(PERMISSION);
	}

	@AuraEnabled
	public static Util_FinancialSystemReceivables.OpenItems getOpenItems(Id accountId) {
		if (!FeatureManagement.checkPermission(PERMISSION)) {
			throw new AuraHandledException('You do not have access to the open items of the financial system.');
		}
		// the user must be able to see the account itself
		if ([SELECT Id FROM Account WHERE Id = :accountId WITH USER_MODE LIMIT 1].isEmpty()) {
			throw new AuraHandledException('Account not found or no access.');
		}
		try {
			return Util_FinancialSystemReceivables.getOpenItems(accountId);
		} catch (Exception e) {
			throw new AuraHandledException('Could not read the open items: ' + e.getMessage());
		}
	}
}
