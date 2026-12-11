Boolean prior = Util_System.getEruIluvatar();
Util_System.setEruIluvatar(true);
try {
  List<Subscription25__Contract_Product__c> l=new List<Subscription25__Contract_Product__c>();
  for (Id i : new List<Id>{'a0VAO000001Vciv2AC','a0VAO000001Vck82AC','a0VAO000001VcnB2AS','a0VAO000001Vco92AC','a0VAO000001Vcst2AC','a0VAO000001Vcum2AC','a0VAO000001Vcwi2AC','a0VAO000001VcxU2AS','a0VAO000001Vcz52AC','a0VAO000001VczA2AS'}) l.add(new Subscription25__Contract_Product__c(Id=i, extId__c=null));
  for (Database.SaveResult r : Database.update(l, false)) System.debug('RES ' + r.isSuccess() + ' ' + r.getErrors());
} finally { Util_System.setEruIluvatar(prior); System.debug('RESTORED=' + Util_System.getEruIluvatar()); }
