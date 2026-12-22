// Administration Named Credential: TM -> GS for NL (1) and DE (5). Revert: set back to nc_FinSysTM_NL / nc_FinSysTM_DE.
List<Subscription25__Administration__c> admins = [SELECT Id, Reseller__c, Subscription25__Named_Credential__c FROM Subscription25__Administration__c WHERE Reseller__c IN ('1','5')];
for (Subscription25__Administration__c a : admins) {
  String before = a.Subscription25__Named_Credential__c;
  a.Subscription25__Named_Credential__c = a.Reseller__c == '1' ? 'nc_FinSysGS_NL' : 'nc_FinSysGS_DE';
  System.debug('SETGS reseller=' + a.Reseller__c + ' before=' + before + ' after=' + a.Subscription25__Named_Credential__c);
}
update admins;
