# D1Mart — Pay Guard

**Scan a merchant QR invoice, pay in stablecoin, and let the contract block tampered invoices before money moves.**

Part of **D1-Group (Daily One Group)**. Testnet prototype for Arbitrum Open
House São Paulo (online buildathon, submission 8 Feb–1 Mar 2027). Built by a
builder/operator testing an idea — not a launched company, not a live store,
not audited, no real payments, no traction claimed.


## The problem

Stablecoins are mostly swapped coin-to-coin. For daily goods and services,
a small merchant needs three things crypto payments usually lack:

1. A QR invoice the payer can trust (recipient/amount cannot be swapped).
2. A spending limit so one bad scan cannot drain a wallet.
3. A receipt both sides can verify later.

## How it works

1. Merchant signs an EIP-712 invoice: merchant, payer (optional), token,
   amount, fee, fee recipient, expiry, nonce, memo hash. The QR carries it.
2. Payer sets a per-token session spending cap in the contract
   (fail-closed: no cap = no payment).
3. Payer pays directly, or a relayer submits with the payer's EIP-712
   authorization binding the exact invoice and the maximum fee accepted.
4. Contract verifies signature, allowlist, expiry, replay, cap; pulls via
   allowance straight to the merchant (never custodies funds); checks
   balance deltas so fee-on-transfer tokens cannot short-change; stores a
   receipt hash and emits `PaymentReceipt`.

## Fee model (honest)

- Stablecoin payment fee for the user is **0 when sponsored** (`feeAmount = 0`).
  Sponsorship is an off-chain/relayer policy, not magic: someone pays gas.
- If the payer has no native gas (ETH/BNB), a relayer may deduct a quoted
  fee **in the same stablecoin** (USDT/USDC/USDG), only up to the
  payer-approved maximum, enforced on-chain (`FeeExceedsApprovedMax`,
  payer authorization binds `maxFee`).
- ETH/SOL/BTC are not the payment asset; converting them still costs fees.

## Security model

- Merchant signature binds every invoice field → QR recipient/amount
  substitution reverts (`BadMerchantSignature`).
- Replay: invoice id marked used before transfers; cancelled invoices blocked.
- Cap: amount + fee count against the payer's window cap.
- Reentrancy lock; effects before interactions; balance-delta checks.
- Admin: owner manages token allowlist and unpauses; guardian may only pause.
  **No admin withdrawal/drain function exists.** Two-step ownership.
- Signatures: EIP-712 domain recomputed with live chainId (no cross-chain
  replay), low-s enforced.
- Invoice lifetime capped at 30 days (`MAX_INVOICE_VALIDITY`) so a leaked or
  photographed QR dies on its own; cap windows capped at 365 days so
  window arithmetic can never overflow.
- Token responses are strict: `balanceOf` must return exactly 32 bytes,
  `transferFrom` must return true or nothing; malformed returndata reverts.
- Receipt hash is deterministic from invoice + payer (no timestamp):
  `verifyReceiptFor` recomputes it and matches the stored record, so anyone
  can check a receipt without trusting the presenter.

## Run the proof

```bash
export PATH=$HOME/.foundry/bin:$PATH
forge test -vv   # 26 tests
```

Open `demo/index.html` in a browser for the mobile demo (local simulation of
the same rules; labelled prototype). The demo uses plain Indonesian labels,
one 3-step flow (scan → check & pay → receipt), large touch targets,
visible merchant/amount/fee/remaining-cap/expiry, aria-live results and
keyboard focus outlines; no wallet/gas jargon on the first screen.

## Deployment (Arbitrum Sepolia testnet, 10 Dec 2026)

- DMartPayGuard: `0x2Be385fcdbbD98Bc72F27a63f481B02A7fbFAE61`
  https://sepolia.arbiscan.io/address/0x2Be385fcdbbD98Bc72F27a63f481B02A7fbFAE61
- Mock USDG (test token only, no value): `0x49C1205aEcDe88d2Cd0122e67C7681711776BC6b`
- Proof payment: merchant-signed invoice for 25 mUSDG paid under a 25/day
  cap, fee 0, receipt verified on-chain (`verifyReceiptFor` = true):
  https://sepolia.arbiscan.io/tx/0x58369cb9fff5991b17f56a419d0a57f6809bd8ff7f299aed4c5e9d7eb18a28ec
- Testnet only. No mainnet deployment, no real funds.

## Limitations

- No real USDG integrated yet (mock
  6-decimal stablecoin in tests); USDG integration is planned because the
  buildathon gives it extra consideration.
- Merchant must be an EOA signer (no ERC-1271 smart-wallet merchants yet).
- Payers must grant ERC-20 allowance to the guard; cap + allowance together
  bound exposure. Allowlist governance is a trust assumption: a malicious
  allowlisted token could misreport balances.
- `windowSeconds = 0` means the cap resets every payment (per-payment cap).
- Internal AI-assisted self-audit only (`docs/AUDIT.md`); not an independent
  audit. Do not use with real funds.

## Roadmap (D-mart philosophy)

- **D-Vault**: payer vault with per-merchant limits and recovery policy.
- **D-trade**: convert volatile assets to stablecoin at point of sale.
- **D-stake**: participation/staking layer after real payment flow exists.
- Three-chain access (Arbitrum One, Robinhood Chain, one more) after the
  single-chain payment loop is proven with real merchants.

## Licence

MIT
