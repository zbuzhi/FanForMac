# Permissions and recovery

Reading metrics and opening FanForMac require no administrator access. Launch at login is optional and registers the ordinary menu bar app through [SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice). It never starts a fan boost at login.

## Monitoring and notifications

Top processes are sampled only while the ranking view is open. The app reads process counters and resolves the names of the top five, without collecting paths or command lines. The app does not persist the list. CPU and disk alerts are disabled initially. Enabling them can request notification permission. Notifications are generated locally, contain no process names and never authorize fan control.

## A boost session

1. The UI can call the read side of AppleSMC. The build checks that the UI contains neither of the two control functions.
2. An explicit boost or restore uses a macOS administrator dialog. The application never accepts a password. It stages the signed helper in a private temporary directory and verifies its SHA-256 against the digest compiled into the UI before running it.
3. The helper checks the model and expected one- or two-fan layout. A root-owned advisory lock prevents two FanForMac writers. The empty lock file under `/private/var/run` does not keep the process running.
4. It refuses to begin if control is already manual. SMC writes are limited to the test flag, fan modes and the firmware's own maximum for each target. There is no custom RPM, fan-off setting or arbitrary write command.
5. The helper observes its own monotonic deadline, stop signals, the app PID and a per-session directory marker. A boost lasts at most 300 seconds after target verification. It tries to release each mode and, when used, the test flag independently, then checks them again. It does not install a privileged service.

Only approve a prompt you initiated. An ad hoc signature and a bundled digest do not authenticate the publisher. If distributing a Developer ID build, sign the helper **before** computing its digest. Re-signing it afterward invalidates the check.

## Recovery

Fan control uses an undocumented interface. Do not run multiple fan tools together. A forced helper termination, loss of power or firmware errors may interrupt cleanup. With other fan tools closed, choose **Restore automatic control** in the panel or use the following commands from the project directory.

```sh
FanForMac.app/Contents/MacOS/fanctl status
sudo FanForMac.app/Contents/MacOS/fanctl auto
FanForMac.app/Contents/MacOS/fanctl status
```

Check for **auto**. The fans may still be spinning. If restoration cannot be confirmed, restart the Mac and check again.

## Reporting problems

Include the model identifier, OS version, FanForMac version, symptom and the sanitized output of `fanctl status`. Never post complete IORegistry dumps, serial numbers, account names or administrator credentials. For sensitive issues use the repository's private vulnerability reporting option when available.
