trigger EmailMessage on EmailMessage (before update) {
	Svc_EmailBounce.flag(Trigger.new, Trigger.oldMap);
}
