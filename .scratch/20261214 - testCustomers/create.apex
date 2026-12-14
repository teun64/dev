// Masked NL test customers (modelled on a prod NL MiBlack (Black.12) customer, platform 1). Run: sf apex run -o dev -f create.apex
// Scenario letters in 'run' below: A new / B renewal today / C automatic renewal (16 months)
Set<String> run = new Set<String>{ 'E' };
Date today = Date.today();
Map<String, Date> starts = new Map<String, Date>{ 'A' => today, 'B' => today.addYears(-1), 'C' => today.addMonths(-16), 'D' => today.addYears(-1).addDays(1), 'E' => today.addYears(-1).addDays(2) };
Map<String, String> names = new Map<String, String>{ 'A' => 'Testbedrijf Alpha B.V.', 'B' => 'Testbedrijf Bravo B.V.', 'C' => 'Testbedrijf Charlie B.V.', 'D' => 'Testbedrijf Delta B.V.', 'E' => 'Testbedrijf Echo B.V.' };
Map<String, String> plates = new Map<String, String>{ 'A' => 'XX001A', 'B' => 'XX002B', 'C' => 'XX003C', 'D' => 'XX004D', 'E' => 'XX005E' };
Map<String, String> vins = new Map<String, String>{ 'A' => 'XTEST000000000001', 'B' => 'XTEST000000000002', 'C' => 'XTEST000000000003', 'D' => 'XTEST000000000004', 'E' => 'XTEST000000000005' };

String call(String endpoint, Map<String, Object> body) {
  RestRequest req = new RestRequest(); req.requestURI = '/services/apexrest/' + endpoint; req.httpMethod = 'POST';
  req.requestBody = Blob.valueOf(JSON.serialize(body)); RestContext.request = req; RestContext.response = new RestResponse();
  Util_Rest.RestResult r;
  if (endpoint == 'UpsertAccount') r = Rest_UpsertAccount.handleAction();
  else if (endpoint == 'UpsertHardware') r = Rest_UpsertHardware.handleAction();
  else if (endpoint == 'UpsertInstallation') r = Rest_UpsertInstallation.handleAction();
  else r = Rest_UpsertContract.handleAction();
  return endpoint + ' -> ' + r.success + ' ' + String.join(r.messages, ' | ');
}
for (String s : run) {
  String n = ('A'.equals(s) ? '1' : 'B'.equals(s) ? '2' : 'C'.equals(s) ? '3' : 'D'.equals(s) ? '4' : '5');
  String acc = '9100' + n, hw = '9200' + n, inst = '9300' + n, ctr = '9400' + n, con = '9500' + n;
  Map<String, Object> mc = new Map<String, Object>{ 'id' => con, 'accountId' => acc, 'firstName' => 'Test', 'surName' => 'Contact ' + s,
    'email' => 'test.contact.' + s.toLowerCase() + '@example.nl.invalid', 'phoneNumber' => '0201234567', 'language' => 'nl', 'street' => 'Teststraat', 'houseNumber' => '1',
    'postalCode' => '1234AB', 'city' => 'Testdorp', 'country' => 'NL', 'type' => 'Main', 'isActive' => true };
  System.debug('RES ' + call('UpsertAccount', new Map<String, Object>{ 'id' => acc, 'platformId' => 1, 'marketId' => '1', 'salesChannelId' => '1', 'name' => names.get(s),
    'isBusiness' => true, 'resellerId' => 1, 'paymentMethodExactCode' => 'p0', 'visitAddress' => mc, 'contactDTOs' => new List<Object>() }));
  System.debug('RES ' + call('UpsertHardware', new Map<String, Object>{ 'id' => hw, 'platformId' => 1, 'accountId' => acc, 'serial' => 'MiTST00' + n, 'hardwareTypeId' => '1' }));
  System.debug('RES ' + call('UpsertInstallation', new Map<String, Object>{ 'id' => inst, 'platformId' => 1, 'accountId' => acc, 'hardwareId' => hw, 'licensePlate' => plates.get(s),
    'chassisNumber' => vins.get(s), 'brand' => 'Testmerk', 'model' => 'Testmodel', 'yearOfManufacture' => '2020' }));
  System.debug('RES ' + call('UpsertContract', new Map<String, Object>{ 'id' => ctr, 'contractId' => ctr, 'platformId' => 1, 'accountId' => acc, 'hardwareId' => hw, 'installationId' => inst,
    'productId' => '392', 'isBaseService' => true, 'startDate' => String.valueOf(starts.get(s)), 'contractTerm' => 12, 'renewalTerm' => 12, 'noticeTerm' => 0, 'invoiceTerm' => 12,
    'quantity' => 1, 'unitPrice' => 22.0, 'prePaid' => true, 'purchaseOrigin' => 'NEW', 'salesChannelId' => '1' }));
}
