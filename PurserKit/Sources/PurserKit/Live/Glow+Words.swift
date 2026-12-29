extension Glow {
    /// While a row glows with a change: the agent that made it, and what the row said before, as
    /// "Purser Agent · was $12.00, Dining". `was` lists what it says no longer.
    func words(_ was: (_ previous: Row) -> [String]) -> String? {
        let was = previous.map(was) ?? []
        let words = [agentName, was.isEmpty ? nil : "was " + was.joined(separator: ", ")]
            .compactMap(\.self)
        return words.isEmpty ? nil : words.joined(separator: " · ")
    }
}

extension RowGlow {
    /// Draws the rows that begin to glow, and draws those again whose glow is over: what they said
    /// before goes with it.
    public func follow(_ draw: @escaping (_ rows: Set<Row.ID>, _ isLit: Bool) -> Void) {
        onChange = { [weak self] ids in
            guard let self else { return }
            let lit = ids.filter { self.state(of: $0) != nil }
            if !lit.isEmpty { draw(lit, true) }
            if lit.count < ids.count { draw(ids.subtracting(lit), false) }
        }
    }
}

/// What of `pairs` changed, as it was. What was empty before has nothing to say.
func replaced(_ pairs: (old: String?, new: String?)...) -> [String] {
    pairs.compactMap { $0.old == $0.new ? nil : $0.old?.nonblank }
}

extension Glow where Row == RegisterTransaction {
    /// What a register's row said, in the order of its columns.
    func words(
        now row: RegisterTransaction, in context: RegisterContext, withBalance: Bool
    ) -> String? {
        words { previous in
            let old = RegisterRowWords(previous, in: context)
            let new = RegisterRowWords(row, in: context)
            return replaced(
                (context.values.day(previous.date), context.values.day(row.date)),
                (old.name, new.name), (old.secondLine, new.secondLine),
                (old.category, new.category), (old.amount, new.amount),
                (withBalance ? old.balance : nil, withBalance ? new.balance : nil))
        }
    }
}

extension Glow where Row == OverviewRow {
    /// What a row of the Overview said. `style` is how its list writes a day.
    public func words(
        now row: OverviewRow, _ values: Values, _ style: Values.DayStyle
    ) -> String? {
        words { old in
            replaced(
                (values.day(old.day, style), values.day(row.day, style)), (old.name, row.name),
                (old.detail, row.detail), (old.category, row.category),
                (old.account, row.account),
                // That an amount is an estimate can be known a moment after it.
                (
                    old.amount == row.amount ? nil : old.amountText(values),
                    old.amount == row.amount ? nil : row.amountText(values)
                ))
        }
    }
}

extension Glow where Row == ListedAccount {
    /// What an account said in a list of them.
    public func words(now account: ListedAccount, _ values: Values) -> String? {
        words { old in
            func balance(_ account: ListedAccount) -> String {
                values.money(account.summary.balance, currency: account.summary.currency)
            }
            return replaced((old.summary.name, account.summary.name))
                + old.badges.filter { !account.badges.contains($0) }
                + replaced((balance(old), balance(account)))
        }
    }
}

extension Glow where Row == HoldingsRow {
    /// What a holding or a lot was before. Its gain follows from these.
    func words(now row: HoldingsRow) -> String? {
        words { old in
            [(HoldingColumn.shares, " shares"), (.value, ""), (.costBasis, " cost")].compactMap {
                let (was, now) = (old.cells[$0.0], row.cells[$0.0])
                guard let was, was.exact?.isEmpty == false, was.text != now?.text else {
                    return nil
                }
                return was.text + $0.1
            }
        }
    }
}
