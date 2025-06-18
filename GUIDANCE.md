# Guidance

Guidance is issued with e.g. `my_journey.proceed(my_next_guidance)`. It may contain:

- `provide`: a map of need/accept names to resources (objects) that satisfy those needs. The names correspond to keys from `waypoint[:needs]` and `waypoint[:accepts]` mappings.
- `satisfy`: a map of symbolic values and tokens referenced in `waypoint[:conditions]` that have been evaluated; mapped to their current values or status. E.g. `{ "$current_time" => <timestamp>, "backup_001" => { status: "complete", success: true } }`
- `dispositions`: A list of cue dispositions, each containing the `token` (if provided when the cue was issued), `disposition` status (e.g. `success`, `skipped`, `started`, `failed`), and other relevant outcome information. Used to satisfy token-based needs declared by the Journey.
- `decision`: the chosen option when responding to `waypoint[:choices]`. For explicit choice maps, provide the choice key. For pattern-based choices, provide a value matching the pattern.
- `command`: a means to deliver out-of-band instructions to the Journey. Commands take precedence over other actions and ignore outstanding needs, conditions, etc. See [Out-of-Band Commands](./COMMANDS.md) for details.
