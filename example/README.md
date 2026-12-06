# Examples

The guided tour is in [`example.md`](example.md). It covers the HTTP client,
Rawly, live WebSocket/SSE/TCP streams, notifications, reactive state, and the
router.

Runnable offline scripts:

```bash
dart run example/quickstart.dart
dart run example/state_app.dart
dart run example/storage_memory.dart
dart run example/io_upload.dart
```

`quickstart.dart` and `state_app.dart` use a mock adapter, so they need no
backend. `io_upload.dart` uploads a real file on mobile or desktop.
`storage_web.dart` is a compile-only IndexedDB example:

```bash
dart compile js example/storage_web.dart -o /tmp/storage_web.js
```
