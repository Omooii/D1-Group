# Internal self-audit — D-mart Pay Guard (8 Dec 2026)

AI-assisted internal review by the builder's agent. **Not an independent
audit.** Scope: `src/DMartPayGuard.sol`, `src/MockStablecoin.sol`.

## Checked

- **Reentrancy**: manual lock on both pay paths; state (used flag, cap spend)
  updated before token calls; balance-delta checks after.
- **Allowance**: contract pulls only via payer allowance, only the signed
  amount + fee, only to signed recipients. Residual risk: unlimited
  allowance + a future contract bug; UI should recommend capped approvals.
- **Fee-on-transfer / rebasing**: merchant and fee-recipient balance deltas
  must equal signed amounts or the whole payment reverts. Tested with a
  1%-skim mock token.
- **Decimals**: contract is raw-unit agnostic; mock uses 6 decimals like
  USDG/USDT/USDC. UI must format per-token decimals before real use.
- **Signature binding**: EIP-712 over all invoice fields; payer authorization
  binds invoiceId + maxFee + deadline; domain includes chainId + contract;
  low-s and v checks. Tampered recipient/amount and relayer fee-raising are
  covered by tests.
- **Admin powers**: allowlist, pause (guardian), unpause (owner), guardian
  set, two-step ownership. No withdraw, sweep, upgrade, or arbitrary call.
  Pause cannot block cap revocation or invoice cancellation.
- **Replay**: used-invoice mapping set before transfers; nonce is part of
  the signed struct; cross-chain replay prevented by domain chainId.

## Second pass (8 Dec 2026, security/comfort/accessibility)

Re-audited invoice tampering, replay, cap, fee max, allowlist, pause/admin,
receipt verification, and demo input handling. Real gaps found and fixed,
each with a regression test (26 tests total now):

- **Invoice lifetime unbounded**: a merchant could sign an invoice payable
  years later; a leaked QR stayed live. Fixed: `MAX_INVOICE_VALIDITY`
  30 days, `InvoiceExpiryTooFar` (testInvoiceExpiryTooFarBlocked).
- **Cap window overflow**: `windowSeconds = type(uint256).max` made
  `windowStart + windowSeconds` overflow, bricking `remainingCap` and
  payments. Fixed: `MAX_CAP_WINDOW` 365 days, `CapWindowTooLong`
  (testCapWindowTooLongBlocked).
- **Loose token returndata**: `balanceOf` accepted >32-byte replies and
  `transferFrom` accepted odd lengths into `abi.decode`. Fixed: exact
  32-byte balance, true-or-empty transfer result, malformed lengths revert
  `TransferFailed` (testMalformedTokenReturndataRejected).
- **Receipt not independently recomputable**: hash included block timestamp,
  so only the stored value could be checked. Fixed: deterministic
  `receiptHashOf` + `verifyReceiptFor` binding invoice, payer and stored
  record; forged receipts for unpaid invoices fail
  (testReceiptRecomputableAndBoundToPayer).
- **Demo XSS/input surface**: results were built with `innerHTML` (static
  strings only, but a bad pattern). Fixed: `textContent`/DOM nodes only,
  restrictive CSP meta, double-pay state lock, expired-QR refusal,
  aria-live status, focus-visible outlines, 60px touch targets, plain
  Indonesian labels, no wallet/gas jargon on the first screen.

## Findings / accepted limitations

- Medium (accepted for prototype): allowlist governance trust — a malicious
  allowlisted token could lie in `balanceOf`. Mitigation before mainnet:
  timelock + public allowlist process, or restrict to canonical USDG/USDT/USDC.
- Low: merchant must be EOA (no ERC-1271). Low: `windowSeconds = 0` resets
  cap each payment (documented). Low: payer resetting own cap resets spent
  (self-policy, intentional).
- No High/Critical found in this internal pass. That is not a safety proof.
