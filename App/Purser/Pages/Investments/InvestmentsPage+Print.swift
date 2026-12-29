extension InvestmentsPage: Reporting {
    /// The view in front, where it has something to print.
    var report: ReportOffer? { (current as? any Reporting)?.report }
}
