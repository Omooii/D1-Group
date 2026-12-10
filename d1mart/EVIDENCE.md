# Evidence — D-mart Pay Guard

Date: 8 Dec 2026 local build; deployed Arbitrum Sepolia 10 Dec 2026. Updated same day for
Tatang's direction: improve security, comfort, easy access without hassle.

## Test command
```bash
export PATH=$HOME/.foundry/bin:$PATH
forge test
```

## Result: 26 passed, 0 failed, 0 skipped
```
[PASS] testAmountTamperBlocked() (gas: 73615)
[PASS] testAttackerCannotForgeMerchantSignature() (gas: 64186)
[PASS] testCancelledInvoiceBlocked() (gas: 120842)
[PASS] testCapAccumulatesAcrossPayments() (gas: 689457)
[PASS] testCapWindowResets() (gas: 340785)
[PASS] testCapWindowTooLongBlocked() (gas: 46010)
[PASS] testExpiredInvoiceBlocked() (gas: 63946)
[PASS] testFeeAboveApprovedMaxBlocked() (gas: 65899)
[PASS] testFeeDeductionWithinApprovedMax() (gas: 261925)
[PASS] testFeeOnTransferTokenRejected() (gas: 164327)
[PASS] testHappyPathSponsoredZeroFee() (gas: 223807)
[PASS] testInvoiceExpiryTooFarBlocked() (gas: 63981)
[PASS] testMalformedTokenReturndataRejected() (gas: 897876)
[PASS] testNoCapSetFailsClosed() (gas: 176367)
[PASS] testNonOwnerCannotAllowlistOrPause() (gas: 64750)
[PASS] testPauseBlocksPaymentButNotCapRevoke() (gas: 169386)
[PASS] testReceiptRecomputableAndBoundToPayer() (gas: 218012)
[PASS] testReceiptTamperFailsVerification() (gas: 201193)
[PASS] testRecipientSubstitutionBlocked() (gas: 83531)
[PASS] testRelayerCannotRaiseFeeBeyondPayerAuth() (gas: 84938)
[PASS] testRelayerWithoutPayerAuthBlocked() (gas: 82568)
[PASS] testReplayBlocked() (gas: 231608)
[PASS] testSpendingCapExceededBlocked() (gas: 82554)
[PASS] testTokenNotAllowlistedBlocked() (gas: 63629)
[PASS] testTwoStepOwnership() (gas: 168212)
[PASS] testZeroAmountBlocked() (gas: 63866)
Suite result: ok. 26 passed; 0 failed; 0 skipped; finished in 30.35ms (46.27ms CPU time)
Ran 1 test suite in 40.49ms (30.35ms CPU time): 26 tests passed, 0 failed, 0 skipped (26 total tests)
```

## Demo
- demo/index.html rendered headless at 460px width; screenshot
  demo/screenshot-mobile.png viewed and verified after the accessibility
  rewrite (plain Indonesian labels, 3-step flow, large touch targets,
  merchant/amount/fee/remaining cap/expiry visible, aria-live result,
  keyboard focus outline, no innerHTML, restrictive CSP meta).
- Flows: safe payment (fee 0, pay button disables, cap remaining updates),
  tampered-QR block with plain-language reason, receipt verification,
  expired-QR refusal (local simulation labelled prototype/not audited).


## On-chain proof (Arbitrum Sepolia, chain 421614, 10 Dec 2026)

- Bridge: 0.02 test ETH arrived on L2 for the task wallet.
- Mock USDG `0x49C1205aEcDe88d2Cd0122e67C7681711776BC6b`
  deploy tx `0x2d71fb1c09bda258db1692af9fbd9ee6dc096a0fa6ac8131841f790e4c73908c`
- DMartPayGuard `0x2Be385fcdbbD98Bc72F27a63f481B02A7fbFAE61`
  deploy tx `0xa32f2bf53b46fa386a3a5cbdc9fffe909b490a3b038feb74d25043aba451666c`
  (two earlier deploy attempts reverted on Arbitrum gas estimation; fixed by
  explicit gas limit — testnet only, no funds lost beyond test gas)
- Allowlist + mint 100 mUSDG + approve 25 + cap 25/day, then a fresh demo
  merchant signed a 25 mUSDG invoice (fee 0); payer paid it:
  tx `0x58369cb9fff5991b17f56a419d0a57f6809bd8ff7f299aed4c5e9d7eb18a28ec`
- Result: merchant balance 25,000,000 raw, payer 75,000,000 raw,
  remaining cap 0, `verifyReceiptFor` returned true.
  Invoice id `0x272b4ff8bfc60e795f5391f870c6dad1063748a4e7d2b02d7eec0f92890d95fe`,
  receipt `0xc18ba6bf986853be8e3428ff42b9eef94963ce64ee5c00c409533d3787534570`.
