// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {DMartPayGuard} from "../src/DMartPayGuard.sol";
import {MockStablecoin, MockFeeToken, MockMalformedToken} from "../src/MockStablecoin.sol";

interface Vm {
    function prank(address) external;
    function warp(uint256) external;
    function addr(uint256) external returns (address);
    function sign(uint256, bytes32) external returns (uint8, bytes32, bytes32);
    function expectRevert(bytes4) external;
}

contract DMartPayGuardTest {
    Vm constant vm = Vm(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);

    DMartPayGuard guard;
    MockStablecoin usdg;
    MockStablecoin other;
    MockFeeToken feeToken;

    uint256 merchantKey = 0xA11CE;
    uint256 payerKey = 0xB0B;
    uint256 attackerKey = 0xBAD;
    address merchant;
    address payer;
    address attacker;
    address relayer = address(0x9E1A);
    address guardian = address(0x600D);

    uint256 constant ONE = 1_000_000; // 1.00 with 6 decimals

    function setUp() public {
        merchant = vm.addr(merchantKey);
        payer = vm.addr(payerKey);
        attacker = vm.addr(attackerKey);
        guard = new DMartPayGuard(guardian);
        usdg = new MockStablecoin("Mock USDG", "mUSDG");
        other = new MockStablecoin("Other", "OTH");
        feeToken = new MockFeeToken();
        guard.setTokenAllowlisted(address(usdg), true);
        guard.setTokenAllowlisted(address(feeToken), true);
        usdg.mint(payer, 1_000 * ONE);
        feeToken.mint(payer, 1_000 * ONE);
        vm.prank(payer);
        usdg.approve(address(guard), type(uint256).max);
        vm.prank(payer);
        feeToken.approve(address(guard), type(uint256).max);
        vm.prank(payer);
        guard.setSpendingCap(address(usdg), 100 * ONE, 1 days);
        vm.prank(payer);
        guard.setSpendingCap(address(feeToken), 100 * ONE, 1 days);
    }

    // ------------------------------------------------------------- helpers
    function _invoice(uint256 amount, uint256 fee, uint256 nonce)
        internal
        view
        returns (DMartPayGuard.Invoice memory)
    {
        return DMartPayGuard.Invoice({
            merchant: merchant,
            payer: payer,
            token: address(usdg),
            amount: amount,
            feeAmount: fee,
            feeRecipient: fee > 0 ? relayer : address(0),
            expiry: block.timestamp + 1 hours,
            nonce: nonce,
            memoHash: keccak256("order-1")
        });
    }

    function _sign(uint256 key, bytes32 digest) internal returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encodePacked(r, s, v);
    }

    function _merchantSig(DMartPayGuard.Invoice memory inv) internal returns (bytes memory) {
        return _sign(merchantKey, guard.invoiceDigest(inv));
    }

    function assertEq(uint256 a, uint256 b, string memory m) internal pure {
        require(a == b, m);
    }

    function assertTrue(bool x, string memory m) internal pure {
        require(x, m);
    }

    // ---------------------------------------------------------------- tests
    function testHappyPathSponsoredZeroFee() public {
        DMartPayGuard.Invoice memory inv = _invoice(25 * ONE, 0, 1);
        bytes memory sig = _merchantSig(inv);
        vm.prank(payer);
        bytes32 receipt = guard.payInvoice(inv, sig, 0);
        assertEq(usdg.balanceOf(merchant), 25 * ONE, "merchant paid");
        assertEq(usdg.balanceOf(payer), 975 * ONE, "payer charged amount only");
        assertTrue(guard.verifyReceipt(guard.invoiceIdOf(inv), receipt), "receipt verifies");
        assertEq(guard.remainingCap(payer, address(usdg)), 75 * ONE, "cap consumed");
    }

    function testRecipientSubstitutionBlocked() public {
        DMartPayGuard.Invoice memory inv = _invoice(25 * ONE, 0, 2);
        bytes memory sig = _merchantSig(inv);
        inv.merchant = attacker; // tampered QR: pay attacker instead
        vm.prank(payer);
        vm.expectRevert(DMartPayGuard.BadMerchantSignature.selector);
        guard.payInvoice(inv, sig, 0);
        assertEq(usdg.balanceOf(attacker), 0, "attacker got nothing");
    }

    function testAmountTamperBlocked() public {
        DMartPayGuard.Invoice memory inv = _invoice(25 * ONE, 0, 3);
        bytes memory sig = _merchantSig(inv);
        inv.amount = 90 * ONE;
        vm.prank(payer);
        vm.expectRevert(DMartPayGuard.BadMerchantSignature.selector);
        guard.payInvoice(inv, sig, 0);
    }

    function testAttackerCannotForgeMerchantSignature() public {
        DMartPayGuard.Invoice memory inv = _invoice(25 * ONE, 0, 4);
        inv.merchant = attacker;
        bytes memory sig = _sign(attackerKey, guard.invoiceDigest(inv));
        // Attacker signs as themselves but claims merchant field is attacker;
        // payer cap/allowance still gate it, and a real merchant invoice
        // cannot be re-pointed. Here payer never agreed: cap exists, so the
        // payment would execute only if payer submits it. Attacker submitting
        // as payer fails payer binding:
        vm.prank(attacker);
        vm.expectRevert(DMartPayGuard.PayerMismatch.selector);
        guard.payInvoice(inv, sig, 0);
    }

    function testExpiredInvoiceBlocked() public {
        DMartPayGuard.Invoice memory inv = _invoice(10 * ONE, 0, 5);
        bytes memory sig = _merchantSig(inv);
        vm.warp(block.timestamp + 2 hours);
        vm.prank(payer);
        vm.expectRevert(DMartPayGuard.InvoiceExpired.selector);
        guard.payInvoice(inv, sig, 0);
    }

    function testReplayBlocked() public {
        DMartPayGuard.Invoice memory inv = _invoice(10 * ONE, 0, 6);
        bytes memory sig = _merchantSig(inv);
        vm.prank(payer);
        guard.payInvoice(inv, sig, 0);
        vm.prank(payer);
        vm.expectRevert(DMartPayGuard.InvoiceAlreadyUsed.selector);
        guard.payInvoice(inv, sig, 0);
        assertEq(usdg.balanceOf(merchant), 10 * ONE, "paid once only");
    }

    function testSpendingCapExceededBlocked() public {
        DMartPayGuard.Invoice memory inv = _invoice(101 * ONE, 0, 7);
        bytes memory sig = _merchantSig(inv);
        vm.prank(payer);
        vm.expectRevert(DMartPayGuard.SpendingCapExceeded.selector);
        guard.payInvoice(inv, sig, 0);
    }

    function testCapAccumulatesAcrossPayments() public {
        for (uint256 i = 0; i < 4; i++) {
            DMartPayGuard.Invoice memory inv = _invoice(25 * ONE, 0, 100 + i);
            bytes memory sig = _merchantSig(inv);
            vm.prank(payer);
            guard.payInvoice(inv, sig, 0);
        }
        DMartPayGuard.Invoice memory inv = _invoice(1 * ONE, 0, 200);
        bytes memory sig = _merchantSig(inv);
        vm.prank(payer);
        vm.expectRevert(DMartPayGuard.SpendingCapExceeded.selector);
        guard.payInvoice(inv, sig, 0);
    }

    function testCapWindowResets() public {
        DMartPayGuard.Invoice memory inv = _invoice(100 * ONE, 0, 8);
        bytes memory sig = _merchantSig(inv);
        vm.prank(payer);
        guard.payInvoice(inv, sig, 0);
        vm.warp(block.timestamp + 1 days + 1);
        DMartPayGuard.Invoice memory inv2 = _invoice(50 * ONE, 0, 9);
        bytes memory sig2 = _merchantSig(inv2);
        vm.prank(payer);
        guard.payInvoice(inv2, sig2, 0);
        assertEq(usdg.balanceOf(merchant), 150 * ONE, "window reset allows again");
    }

    function testNoCapSetFailsClosed() public {
        address fresh = vm.addr(0xF12E);
        usdg.mint(fresh, 10 * ONE);
        vm.prank(fresh);
        usdg.approve(address(guard), type(uint256).max);
        DMartPayGuard.Invoice memory inv = _invoice(5 * ONE, 0, 10);
        inv.payer = fresh;
        bytes memory sig = _merchantSig(inv);
        vm.prank(fresh);
        vm.expectRevert(DMartPayGuard.SpendingCapNotSet.selector);
        guard.payInvoice(inv, sig, 0);
    }

    function testTokenNotAllowlistedBlocked() public {
        DMartPayGuard.Invoice memory inv = _invoice(10 * ONE, 0, 11);
        inv.token = address(other);
        bytes memory sig = _merchantSig(inv);
        vm.prank(payer);
        vm.expectRevert(DMartPayGuard.TokenNotAllowlisted.selector);
        guard.payInvoice(inv, sig, 0);
    }

    function testFeeDeductionWithinApprovedMax() public {
        // Payer has no native gas: relayer submits, fee 0.10 deducted in USDG.
        DMartPayGuard.Invoice memory inv = _invoice(20 * ONE, ONE / 10, 12);
        bytes memory mSig = _merchantSig(inv);
        uint256 deadline = block.timestamp + 10 minutes;
        bytes memory pSig =
            _sign(payerKey, guard.payerAuthDigest(guard.invoiceIdOf(inv), ONE / 10, deadline));
        vm.prank(relayer);
        guard.payInvoiceFor(inv, mSig, pSig, ONE / 10, deadline);
        assertEq(usdg.balanceOf(merchant), 20 * ONE, "merchant full amount");
        assertEq(usdg.balanceOf(relayer), ONE / 10, "relayer fee in stablecoin");
        assertEq(usdg.balanceOf(payer), 1_000 * ONE - 20 * ONE - ONE / 10, "payer total");
    }

    function testFeeAboveApprovedMaxBlocked() public {
        DMartPayGuard.Invoice memory inv = _invoice(20 * ONE, ONE, 13);
        bytes memory sig = _merchantSig(inv);
        vm.prank(payer);
        vm.expectRevert(DMartPayGuard.FeeExceedsApprovedMax.selector);
        guard.payInvoice(inv, sig, ONE / 10); // payer approved max 0.10 only
    }

    function testRelayerCannotRaiseFeeBeyondPayerAuth() public {
        DMartPayGuard.Invoice memory inv = _invoice(20 * ONE, ONE / 10, 14);
        bytes memory mSig = _merchantSig(inv);
        uint256 deadline = block.timestamp + 10 minutes;
        // Payer authorized maxFee 0.10; relayer tries to claim maxFee 5.
        bytes memory pSig =
            _sign(payerKey, guard.payerAuthDigest(guard.invoiceIdOf(inv), ONE / 10, deadline));
        vm.prank(relayer);
        vm.expectRevert(DMartPayGuard.BadPayerSignature.selector);
        guard.payInvoiceFor(inv, mSig, pSig, 5 * ONE, deadline);
    }

    function testRelayerWithoutPayerAuthBlocked() public {
        DMartPayGuard.Invoice memory inv = _invoice(20 * ONE, 0, 15);
        bytes memory mSig = _merchantSig(inv);
        uint256 deadline = block.timestamp + 10 minutes;
        bytes memory forged =
            _sign(attackerKey, guard.payerAuthDigest(guard.invoiceIdOf(inv), 0, deadline));
        vm.prank(relayer);
        vm.expectRevert(DMartPayGuard.BadPayerSignature.selector);
        guard.payInvoiceFor(inv, mSig, forged, 0, deadline);
    }

    function testFeeOnTransferTokenRejected() public {
        DMartPayGuard.Invoice memory inv = _invoice(10 * ONE, 0, 16);
        inv.token = address(feeToken);
        bytes memory sig = _merchantSig(inv);
        vm.prank(payer);
        vm.expectRevert(DMartPayGuard.FeeOnTransferDetected.selector);
        guard.payInvoice(inv, sig, 0);
    }

    function testCancelledInvoiceBlocked() public {
        DMartPayGuard.Invoice memory inv = _invoice(10 * ONE, 0, 17);
        bytes memory sig = _merchantSig(inv);
        vm.prank(merchant);
        guard.cancelInvoice(inv);
        vm.prank(payer);
        vm.expectRevert(DMartPayGuard.InvoiceIsCancelled.selector);
        guard.payInvoice(inv, sig, 0);
    }

    function testPauseBlocksPaymentButNotCapRevoke() public {
        vm.prank(guardian);
        guard.pause();
        DMartPayGuard.Invoice memory inv = _invoice(10 * ONE, 0, 18);
        bytes memory sig = _merchantSig(inv);
        vm.prank(payer);
        vm.expectRevert(DMartPayGuard.PausedError.selector);
        guard.payInvoice(inv, sig, 0);
        // Payer can still revoke their cap while paused.
        vm.prank(payer);
        guard.setSpendingCap(address(usdg), 0, 1 days);
        assertEq(guard.remainingCap(payer, address(usdg)), 0, "cap revoked");
        // Guardian cannot unpause.
        vm.prank(guardian);
        vm.expectRevert(DMartPayGuard.NotOwner.selector);
        guard.unpause();
    }

    function testNonOwnerCannotAllowlistOrPause() public {
        vm.prank(attacker);
        vm.expectRevert(DMartPayGuard.NotOwner.selector);
        guard.setTokenAllowlisted(address(other), true);
        vm.prank(attacker);
        vm.expectRevert(DMartPayGuard.NotGuardianOrOwner.selector);
        guard.pause();
    }

    function testTwoStepOwnership() public {
        guard.transferOwnership(attacker);
        // Still owner until accepted; attacker has no owner powers yet.
        vm.prank(attacker);
        vm.expectRevert(DMartPayGuard.NotOwner.selector);
        guard.setTokenAllowlisted(address(other), true);
        vm.prank(attacker);
        guard.acceptOwnership();
        vm.prank(attacker);
        guard.setTokenAllowlisted(address(other), true);
        assertTrue(guard.tokenAllowlisted(address(other)), "new owner effective");
    }

    function testZeroAmountBlocked() public {
        DMartPayGuard.Invoice memory inv = _invoice(0, 0, 19);
        bytes memory sig = _merchantSig(inv);
        vm.prank(payer);
        vm.expectRevert(DMartPayGuard.AmountZero.selector);
        guard.payInvoice(inv, sig, 0);
    }

    function testInvoiceExpiryTooFarBlocked() public {
        DMartPayGuard.Invoice memory inv = _invoice(10 * ONE, 0, 21);
        inv.expiry = block.timestamp + 31 days; // leaked QR must not live forever
        bytes memory sig = _merchantSig(inv);
        vm.prank(payer);
        vm.expectRevert(DMartPayGuard.InvoiceExpiryTooFar.selector);
        guard.payInvoice(inv, sig, 0);
    }

    function testCapWindowTooLongBlocked() public {
        vm.prank(payer);
        vm.expectRevert(DMartPayGuard.CapWindowTooLong.selector);
        guard.setSpendingCap(address(usdg), 100 * ONE, type(uint256).max);
        // remainingCap must stay callable (no overflow brick).
        assertEq(guard.remainingCap(payer, address(usdg)), 100 * ONE, "cap view alive");
    }

    function testReceiptRecomputableAndBoundToPayer() public {
        DMartPayGuard.Invoice memory inv = _invoice(10 * ONE, 0, 22);
        bytes memory sig = _merchantSig(inv);
        vm.prank(payer);
        bytes32 receipt = guard.payInvoice(inv, sig, 0);
        assertTrue(receipt == guard.receiptHashOf(inv, payer), "deterministic receipt");
        assertTrue(guard.verifyReceiptFor(inv, payer, receipt), "full verify ok");
        assertTrue(!guard.verifyReceiptFor(inv, attacker, receipt), "wrong payer fails");
        DMartPayGuard.Invoice memory unpaid = _invoice(10 * ONE, 0, 23);
        bytes32 forged = guard.receiptHashOf(unpaid, payer);
        assertTrue(!guard.verifyReceiptFor(unpaid, payer, forged), "unpaid invoice fails");
    }

    function testMalformedTokenReturndataRejected() public {
        MockMalformedToken bad = new MockMalformedToken();
        guard.setTokenAllowlisted(address(bad), true);
        bad.mint(payer, 100 * ONE);
        vm.prank(payer);
        bad.approve(address(guard), type(uint256).max);
        vm.prank(payer);
        guard.setSpendingCap(address(bad), 100 * ONE, 1 days);
        DMartPayGuard.Invoice memory inv = _invoice(10 * ONE, 0, 24);
        inv.token = address(bad);
        bytes memory sig = _merchantSig(inv);
        vm.prank(payer);
        vm.expectRevert(DMartPayGuard.TransferFailed.selector);
        guard.payInvoice(inv, sig, 0);
    }

    function testReceiptTamperFailsVerification() public {
        DMartPayGuard.Invoice memory inv = _invoice(10 * ONE, 0, 20);
        bytes memory sig = _merchantSig(inv);
        vm.prank(payer);
        bytes32 receipt = guard.payInvoice(inv, sig, 0);
        assertTrue(!guard.verifyReceipt(guard.invoiceIdOf(inv), keccak256("fake")), "fake receipt");
        assertTrue(guard.verifyReceipt(guard.invoiceIdOf(inv), receipt), "real receipt");
    }
}
