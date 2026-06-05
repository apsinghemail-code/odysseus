# AGENTS.md

Always first study your index first: specs/_readme.md

If you receive new user input that is relevant to the truth of the specs, update the specs to reflect that.

Make tests and regression tests whenever possible.

Do not read `.env` files. Treat `.env*` as secrets-only inputs and never print or expose their values.

Keep specs as implementation truth only. Put planning, research, knowledge, branch plans, and decisions under `docs/`.