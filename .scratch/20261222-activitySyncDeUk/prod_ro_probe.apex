for (String c : new List<String>{'nc_FinSysRO_DE','nc_FinSysRO_UK'}) {
  try {
    HttpRequest r = new HttpRequest();
    r.setEndpoint('callout:' + c + '/api/v1/current/Me?$select=CurrentDivision,FullName');
    r.setMethod('GET'); r.setHeader('Accept','application/json'); r.setTimeout(20000);
    HttpResponse s = new Http().send(r);
    System.debug('PROBE ' + c + ' ' + s.getStatusCode() + ' ' + s.getBody().left(300));
  } catch (Exception e) { System.debug('PROBE ' + c + ' EX ' + e.getMessage()); }
}
