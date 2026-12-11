Date td=Date.newInstance(2026,11,30);
try {
Subscription25.Neko_Contract_0.ContractProductCorrectorInput i00754184 = new Subscription25.Neko_Contract_0.ContractProductCorrectorInput();
i00754184.contractProductIds = new Set<Id>{'a0VAO000001Vco92AC'}; i00754184.createCorrectionsFrom = td.addDays(1); i00754184.saveCorrections = true;
Subscription25.Neko_Contract_0.ContractProductCorrector c00754184 = new Subscription25.Neko_Contract_0.ContractProductCorrector(i00754184);
c00754184.runCorrection(); c00754184.saveCorrection();
Database.update(new Subscription25__Contract_Product__c(Id='a0VAO000001Vco92AC', Service_End_Date__c=td, Subscription25__Termination_Date__c=td, Subscription25__Exclude_From_Corrections__c=true));
Database.update(new Contract(Id='800AO000000QXpaYAG', Termination_Method__c='Full Credit', Subscription25__Termination_Date__c=td, Service_End_Date__c=td));
System.debug('OK 00754184');
} catch (Exception e) { System.debug('FAIL 00754184 ' + e.getMessage()); }
try {
Subscription25.Neko_Contract_0.ContractProductCorrectorInput i00754191 = new Subscription25.Neko_Contract_0.ContractProductCorrectorInput();
i00754191.contractProductIds = new Set<Id>{'a0VAO000001Vcst2AC'}; i00754191.createCorrectionsFrom = td.addDays(1); i00754191.saveCorrections = true;
Subscription25.Neko_Contract_0.ContractProductCorrector c00754191 = new Subscription25.Neko_Contract_0.ContractProductCorrector(i00754191);
c00754191.runCorrection(); c00754191.saveCorrection();
Database.update(new Subscription25__Contract_Product__c(Id='a0VAO000001Vcst2AC', Service_End_Date__c=td, Subscription25__Termination_Date__c=td, Subscription25__Exclude_From_Corrections__c=true));
Database.update(new Contract(Id='800AO000000QXuPYAW', Termination_Method__c='Full Credit', Subscription25__Termination_Date__c=td, Service_End_Date__c=td));
System.debug('OK 00754191');
} catch (Exception e) { System.debug('FAIL 00754191 ' + e.getMessage()); }
try {
Subscription25.Neko_Contract_0.ContractProductCorrectorInput i00754190 = new Subscription25.Neko_Contract_0.ContractProductCorrectorInput();
i00754190.contractProductIds = new Set<Id>{'a0VAO000001Vcum2AC'}; i00754190.createCorrectionsFrom = td.addDays(1); i00754190.saveCorrections = true;
Subscription25.Neko_Contract_0.ContractProductCorrector c00754190 = new Subscription25.Neko_Contract_0.ContractProductCorrector(i00754190);
c00754190.runCorrection(); c00754190.saveCorrection();
Database.update(new Subscription25__Contract_Product__c(Id='a0VAO000001Vcum2AC', Service_End_Date__c=td, Subscription25__Termination_Date__c=td, Subscription25__Exclude_From_Corrections__c=true));
Database.update(new Contract(Id='800AO000000QXwIYAW', Termination_Method__c='Full Credit', Subscription25__Termination_Date__c=td, Service_End_Date__c=td));
System.debug('OK 00754190');
} catch (Exception e) { System.debug('FAIL 00754190 ' + e.getMessage()); }
try {
Subscription25.Neko_Contract_0.ContractProductCorrectorInput i00754185 = new Subscription25.Neko_Contract_0.ContractProductCorrectorInput();
i00754185.contractProductIds = new Set<Id>{'a0VAO000001Vcwi2AC'}; i00754185.createCorrectionsFrom = td.addDays(1); i00754185.saveCorrections = true;
Subscription25.Neko_Contract_0.ContractProductCorrector c00754185 = new Subscription25.Neko_Contract_0.ContractProductCorrector(i00754185);
c00754185.runCorrection(); c00754185.saveCorrection();
Database.update(new Subscription25__Contract_Product__c(Id='a0VAO000001Vcwi2AC', Service_End_Date__c=td, Subscription25__Termination_Date__c=td, Subscription25__Exclude_From_Corrections__c=true));
Database.update(new Contract(Id='800AO000000QXyEYAW', Termination_Method__c='Full Credit', Subscription25__Termination_Date__c=td, Service_End_Date__c=td));
System.debug('OK 00754185');
} catch (Exception e) { System.debug('FAIL 00754185 ' + e.getMessage()); }
try {
Subscription25.Neko_Contract_0.ContractProductCorrectorInput i00754186 = new Subscription25.Neko_Contract_0.ContractProductCorrectorInput();
i00754186.contractProductIds = new Set<Id>{'a0VAO000001VcxU2AS'}; i00754186.createCorrectionsFrom = td.addDays(1); i00754186.saveCorrections = true;
Subscription25.Neko_Contract_0.ContractProductCorrector c00754186 = new Subscription25.Neko_Contract_0.ContractProductCorrector(i00754186);
c00754186.runCorrection(); c00754186.saveCorrection();
Database.update(new Subscription25__Contract_Product__c(Id='a0VAO000001VcxU2AS', Service_End_Date__c=td, Subscription25__Termination_Date__c=td, Subscription25__Exclude_From_Corrections__c=true));
Database.update(new Contract(Id='800AO000000QXz0YAG', Termination_Method__c='Full Credit', Subscription25__Termination_Date__c=td, Service_End_Date__c=td));
System.debug('OK 00754186');
} catch (Exception e) { System.debug('FAIL 00754186 ' + e.getMessage()); }
try {
Subscription25.Neko_Contract_0.ContractProductCorrectorInput i00754183 = new Subscription25.Neko_Contract_0.ContractProductCorrectorInput();
i00754183.contractProductIds = new Set<Id>{'a0VAO000001Vcz52AC'}; i00754183.createCorrectionsFrom = td.addDays(1); i00754183.saveCorrections = true;
Subscription25.Neko_Contract_0.ContractProductCorrector c00754183 = new Subscription25.Neko_Contract_0.ContractProductCorrector(i00754183);
c00754183.runCorrection(); c00754183.saveCorrection();
Database.update(new Subscription25__Contract_Product__c(Id='a0VAO000001Vcz52AC', Service_End_Date__c=td, Subscription25__Termination_Date__c=td, Subscription25__Exclude_From_Corrections__c=true));
Database.update(new Contract(Id='800AO000000QY0bYAG', Termination_Method__c='Full Credit', Subscription25__Termination_Date__c=td, Service_End_Date__c=td));
System.debug('OK 00754183');
} catch (Exception e) { System.debug('FAIL 00754183 ' + e.getMessage()); }
try {
Subscription25.Neko_Contract_0.ContractProductCorrectorInput i00754189 = new Subscription25.Neko_Contract_0.ContractProductCorrectorInput();
i00754189.contractProductIds = new Set<Id>{'a0VAO000001VczA2AS'}; i00754189.createCorrectionsFrom = td.addDays(1); i00754189.saveCorrections = true;
Subscription25.Neko_Contract_0.ContractProductCorrector c00754189 = new Subscription25.Neko_Contract_0.ContractProductCorrector(i00754189);
c00754189.runCorrection(); c00754189.saveCorrection();
Database.update(new Subscription25__Contract_Product__c(Id='a0VAO000001VczA2AS', Service_End_Date__c=td, Subscription25__Termination_Date__c=td, Subscription25__Exclude_From_Corrections__c=true));
Database.update(new Contract(Id='800AO000000QY0gYAG', Termination_Method__c='Full Credit', Subscription25__Termination_Date__c=td, Service_End_Date__c=td));
System.debug('OK 00754189');
} catch (Exception e) { System.debug('FAIL 00754189 ' + e.getMessage()); }
