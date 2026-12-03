# Runbooks

One file per alert. Every alert carries a `runbook_url` pointing here — an alert
without a runbook is an alert someone silences at 3am.

Format: what it means, how to confirm it's real, what to check, how to mitigate,
when to escalate. Short on purpose.

| Alert | Severity |
|---|---|
| [InventorySvcAvailabilityBudgetBurnFast](InventorySvcAvailabilityBudgetBurnFast.md) | critical — page |
| [InventorySvcLatencyBudgetBurnFast](InventorySvcLatencyBudgetBurnFast.md) | critical — page |
| [InventorySvcNoReplicasAvailable](InventorySvcNoReplicasAvailable.md) | critical — page |
| [InventorySvcPodRestarting](InventorySvcPodRestarting.md) | warning |
| [InventorySvcDatabaseConnectionsHigh](InventorySvcDatabaseConnectionsHigh.md) | warning |
