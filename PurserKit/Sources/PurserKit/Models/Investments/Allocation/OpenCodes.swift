import PurserAPI

// The codes of a read that may gain new ones: the words of the server, known here or not.

extension Components.Schemas.MixClassOut {
    var key: String { _class.value1?.rawValue ?? _class.value2 ?? "" }
}

extension Components.Schemas.LocationRowOut {
    var key: String { _class.value1?.rawValue ?? _class.value2 ?? "" }
}

extension Components.Schemas.PerfRowOut {
    var kindKey: String { kind.value1?.rawValue ?? kind.value2 ?? "" }
}

extension Components.Schemas.PerfStepOut {
    var kindKey: String { kind.value1?.rawValue ?? kind.value2 ?? "" }
}
