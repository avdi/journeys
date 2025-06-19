# Waypoints

A Waypoint is a dictionary / hash lookup or compatible object which contains keys for:

- **status**: one of: 
	- `ready` to start
	- `pending` some external `conditions`(s) to be fulfilled (listed in` waypoint[:conditions]`); and/or some named resource(s) to be `provide`d (listed in `waypoint[:needs]`); and/or external actions to be invoked (listed in `waypoint[:cues]`); and or a `decision` to be issued for options listed in `waypoint[:choices]`
	- `sojourn`: a sub-journey is ready to start or in progress; see its status
	- `progress`: paused to report progress at some natural breaking point. Such as finishing one iteration, or having expended a certain amount of time waiting on I/O. Specifics found in `waypoint[:report]`.
	- `setback`: a non-fatal problem has arisen. Details in `waypoint[:problem]`.
	- `failure`: a non-recoverable problem has arisen. Details in `waypoint[:problem]`.
- **path**: the current Journey Path, e.g. `inbox_load[joe@example.org]/email_fetch[joe@example.org,12345]`
- **needs**: a mapping from names to resource specifications that must be `provide`d before the journey can continue. Needs are about **obtaining** specific resources or results. Each specification can be a simple Pattern or a hash containing `pattern`, `get` (callable), and `default` properties. Names may use structured patterns like `user[42]` or `random_number[100]+` for regex/glob matching.
- **accepts**: a mapping from names to resource specifications (similar to `needs`) that *may* be `provide`d to influence further processing, but which are not blocking. Uses the same structure as needs.
- **conditions** that must be `satisfy`-d. Conditions are about **waiting** for external state to become true.
- **cues** for side-effecting operations to be performed on behalf of the journey. Each cue is a dictionary containing an `action` key and optionally a `token` key for coordination. See [Cues and External Actions](./CUES.md) for details.
- **choices** for externalizing decisions. See [Choices and Decisions](./CHOICES.md) for details.
- **report**: information about what has been done for the `progress`  status.
- **problem**: corresponding to `setback` or `failure`.
- **sojourn**: 
  - **identifier**: A valid Journey Identifier, e.g. `email_fetch[joe@example.org,12345]`.
  - **journey**: a Journey object matching the identifier. Note that this attribute is considered "advisory": in most cases this is the object that will be used, but the Guide does have the opportunity to ignore it e.g. for testing purposes.
- **command_result**: (optional) appears after proceeding with a command, containing the results of out-of-band command execution. See [Out-of-Band Commands](./COMMANDS.md) for details.
- **notes**: loosely structured ephemeral info about the current state
