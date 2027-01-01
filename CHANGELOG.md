# Changelog

## 0.1.0

- Add asynchronous socket and worker-backed file adapters.
- Add structured watch and process drivers.
- Add Net.TCP streams and listeners to the poller, the watches and both drivers.
- Add guarded `ReadSome` and `WriteSome` to the watches and both drivers.
- Keep the poller slot of a registration that could not be removed. `Cancel`
  and `Wait` retry the removal.
- Accept a closed socket as proof that its registration is gone.
- Change to an unchanged interest without a host call on a persistent connection.
- Add the client `examples/peers`, four TCP sessions on one loop.
