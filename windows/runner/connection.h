#ifndef RUNNER_CONNECTION_H_
#define RUNNER_CONNECTION_H_

// Whether there is internet, for the same channel. True when Windows doesn't say.
bool HasInternet();

// Whether the PC is online over a connection that isn't paid for by use, for
// `holdfast/connection` (lib/platform/connection.dart). False when Windows
// doesn't say.
bool IsConnectionFree();

#endif  // RUNNER_CONNECTION_H_
