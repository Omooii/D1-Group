# Lessons — D-mart Pay Guard

- Strong action first: scan QR → safe payment settles → tampered QR blocked →
  receipt verified. The ecosystem (D-trade/D-stake/D-Vault) is roadmap, not
  the MVP claim.
- Honest fee language wins trust: "user fee 0 for sponsored stablecoin
  payment" plus an on-chain max-fee deduction path beats claiming "gasless".
- Builder/operator framing: idea + prototype + proof, no founder/company/
  audit/traction claims without evidence.
- Fail-closed defaults (no cap = no payment) make the safety story testable.
- Balance-delta checks are cheap insurance against fee-on-transfer tokens.
- Comfort is a security feature: plain language, one clear flow, big touch
  targets and visible cap/fee/expiry stop users approving what they do not
  understand. Bound every lifetime (invoice expiry, cap window) so leaked
  artifacts and overflow edge cases die on their own.
