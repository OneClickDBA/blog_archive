# Kogarasu-Maru · Oracle RMAN clone rotation

Historical Oracle 12.2 example by Jorge Holgado Alvarez. The earliest located revision is dated 2019-05-08. This archive supports the OneClickDBA article *Refresh an Oracle clone with RMAN while keeping yesterday’s clone available*.

Kogarasu-Maru used two disposable database slots on Clusterware and ASM. It used the maximum application event ID to choose a slot, queried the recovery catalog for a candidate SCN, and generated a backup-based RMAN duplicate with historical tablespaces excluded. After duplication it checked the application marker, handled the partially restored application table, and restarted the candidate through Clusterware.

- [kogarasu-maru.sh](kogarasu-maru.sh) contains the original workflow with example schema names, database names, Oracle paths, disk groups, and network addresses. The catalog database and site keys are configuration values.
- [kogarasu-maru.config.example](kogarasu-maru.config.example) shows the configuration shape with empty credentials and illustrative values. Local configuration and logs are ignored by Git.

This is source for reading and comparison with the article. Its historical execution path includes database shutdown, filesystem and ASM deletion, shared catalog edits, and shell tracing that can write expanded commands to logs. The original test mode can still reach catalog changes and post-restore actions. The article describes a separate verification and handoff design for a new implementation.
