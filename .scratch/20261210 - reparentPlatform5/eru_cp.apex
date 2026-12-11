Boolean prior = Util_System.getEruIluvatar();
Util_System.setEruIluvatar(true);
try {
  Subscription25__Contract_Product__c p = new Subscription25__Contract_Product__c(Id='a0VAO000001Vciv2AC', extId__c=null);
  Database.SaveResult r = Database.update(p, false);
  System.debug('CP ok=' + r.isSuccess() + ' ' + r.getErrors());
} finally { Util_System.setEruIluvatar(prior); System.debug('RESTORED=' + Util_System.getEruIluvatar()); }
