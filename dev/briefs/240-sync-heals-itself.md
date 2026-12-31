# 240. A dropped connection to iCloud heals itself (round 45)

George: "my iPhone says 'CKErrorDomain error 4' and cannot seem to reconnect. I'm glad the bolt notified me as such, but sync issues are unacceptable."

**Known.** Error 4 is `CKError.networkFailure`. The Mac had it too, twice (2026-12-30, 15:17:57 and 15:28:22), and its system log shows all of it: `cloudd` keeps an HTTP/3 connection
to `gateway.icloud.com` and put `CKFetchDatabaseChanges` on it after it had silently died (keep-alives sent 4, acknowledged 0). Six seconds later the connection was closed
("keepalive limit reached"), `NSURLErrorDomain -1005`, handed on as error 4 with `CKRetryAfter = 3`. The next sync, five seconds later, opened a new connection and went through in
0.4 s. On the Mac that is a blip. On the iPhone it lasts. Its sync log may arrive during the night (the supervisor sends it on); until then find by reading and by tests what can
make it last. Suspects:
- `fetch()` gives up at the first failure, `send()` is then never reached, and what waits here stays.
- The pump (`SyncEngine.pumpAfter`) waits 1, 5, 30, 120, 600 s, ignores `CKRetryAfter`, and stands still while the app is suspended. A person who looks for ten seconds meets the dead
  connection each time (the request itself may take up to 60 s to fail) and never the healthy try after it. A silent push has 25 s.
- A fetch that never returns (the app suspended in the middle of it, `cloudd`'s XPC interrupted) leaves the status `fetching`, and the pump waits for an end that does not come.
- `networkReturned()` hears only "it came back", not Wi-Fi to cellular.

**To build**
1. **Tried again inside the same sync.** A passing failure (`networkFailure`, `networkUnavailable` with a satisfied path, `serverResponseLost`, `serviceUnavailable`, `zoneBusy`,
   `requestRateLimited`, with a `CKRetryAfter` of a few seconds or none) is tried again at once, after `CKRetryAfter` or a second, up to three tries, before the brain or the person hears
   of it. A fetch that failed for good for this sync does not keep what waits here from being sent, where the rules T1 to T14 allow it (say why if they do not).
2. **A sync always ends.** One that has shown no sign of life for a while (decide how long; a large first fetch shows signs all the time) is cancelled and started again. Coming forward
   starts a new one even if the old one hangs. Never two at once.
3. **The pump** honors `CKRetryAfter`, and while the app is in front and the path is satisfied waits no longer than 30 s between tries for a network failure. Any change of the path
   (interface, expensive, a VPN) is a reason to try now. In the background it stays as sparing as it is, and `requestRateLimited` is always respected.
4. **Words.** Nobody ever reads "CKErrorDomain" or a number again, anywhere (bolt, Settings, Shared Tasks, the Mac's sidebar, a toast): every `CKError.Code` has plain words, held by a test
   that goes through all of them. A network failure is not red: it reads as offline does ("Can't reach iCloud. Trying again in 20 s"), with **Try Now** wherever the words stand. George
   likes that the bolt told them, so it still does, after the tries of point 1 have failed.
5. **The sync log tells the cause the next time**: for each failure the code's name, the underlying domain and code, `CKRetryAfter`, how long the request took, the kind of path, whether the
   app was in front, which try it was. No names, no addresses.

**Rules.** Nothing about how a store moves, what is deleted or how records settle changes. CloudKit is not asked by you, in no environment: `FakeTransport`, `FakeCloud` and rules as pure
functions. Time comes from a clock the tests hold. `dev/SYNC-ENGINE.md` sections 6 and 6a are the contract and get your changes. A reviewer reads your diff afterwards, told to lose a change
with it.
