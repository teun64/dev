/** 20261202 TRi Controller of the list view button "Release finalize" on invoices (page InvoiceFinalizeRelease). */
public with sharing class Ctrl_InvoiceFinalizeRelease {
	private final ApexPages.StandardSetController setCtrl;
	public Integer selectedCount { get; private set; }
	public Integer stuckCount { get; private set; }

	public Ctrl_InvoiceFinalizeRelease(ApexPages.StandardSetController ctrl) {
		this.setCtrl = ctrl;
		Set<Id> ids = selectedIds();
		this.selectedCount = ids.size();
		this.stuckCount = Inv_FinancialSystemFinalizeRelease.stuck(ids).size();
	}

	private Set<Id> selectedIds() {
		return new Map<Id, SObject>(this.setCtrl.getSelected()).keySet();
	}

	public PageReference release() {
		Integer n = Inv_FinancialSystemFinalizeRelease.release(selectedIds());
		ApexPages.addMessage(new ApexPages.Message(ApexPages.Severity.CONFIRM,
			n + ' invoice(s) released: they are finalized again within a few minutes (next Minut run).'));
		this.stuckCount = 0;
		return null;
	}

	public PageReference back() {
		return this.setCtrl.cancel();
	}
}
