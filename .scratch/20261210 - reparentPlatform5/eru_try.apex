Boolean prior = Util_System.getEruIluvatar();
System.debug('PRIOR=' + prior);
Util_System.setEruIluvatar(true);
try {
  Contract c = new Contract(Id='800AO000000QXhoYAG', AccountId='001bR00000mP8LOQA0');
  Database.SaveResult r = Database.update(c, false);
  System.debug('CONTRACT ok=' + r.isSuccess() + ' ' + r.getErrors());
  Subscription25__Contract_Product__c p = new Subscription25__Contract_Product__c(Id='a0VAO000001Vciv2AC', Subscription25__Contract__c='800Tx00000pAHwjIAG');
  Database.SaveResult r2 = Database.update(p, false);
  System.debug('CP ok=' + r2.isSuccess() + ' ' + r2.getErrors());
} catch (Exception e) { System.debug('EXC ' + e.getMessage()); }
finally { Util_System.setEruIluvatar(prior); System.debug('RESTORED=' + Util_System.getEruIluvatar()); }
