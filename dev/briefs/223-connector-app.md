# 223: HITList's side of the connector (the supervisor's own)

`ROUND-42.md` has the contract. Core: the messages and requests (`ConnectorProtocol.swift`). App: `ClaudeAccountConnector.swift` (the
socket, whose life follows the switch, the app and the network; a call run once and only after `go`; the copy, a few seconds after a
change), the push that wakes an iPhone (`claude` in its body), `ClaudeIntegration` and Settings → Claude (the account group: switch,
address, code, who is connected, what each device lets Claude see, the copy, disconnect; "Let Claude delete and organize"), the
docs, What's New, the change log.
