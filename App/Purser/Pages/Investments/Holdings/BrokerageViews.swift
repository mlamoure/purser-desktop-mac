import PurserKit

/// The views of investments on a brokerage account's own page, before those of its register.
@MainActor enum BrokerageViews {
    static func make(
        for page: AccountPage
    ) -> [(view: PageView, content: any InvestmentView)] {
        let place = InvestmentPlace(
            context: page.context, account: page.id,
            choices: page.investmentChoices)
        return InvestmentSlots.views(taxed: page.model?.account?.taxTreatment == "taxable")
            .map { ($0.view, $0.make(place)) }
    }
}
