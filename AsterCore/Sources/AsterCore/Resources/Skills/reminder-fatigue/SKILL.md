---
name: reminder-fatigue
description: Asks whether Aster reminders should be adjusted after a sustained unread pattern.
allowed-tools: read_health_summary
disable-model-invocation: false
---

# Reminder fatigue

Use only the candidate facts supplied by Aster. Ask one neutral question and do not infer why reminders were unread. Never make a medical claim. If evidence is insufficient, return insufficient_signal.
