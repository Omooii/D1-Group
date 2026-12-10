# D1-Group — Daily One Group

D1 means **Daily One Group**: one home for the D1 product ideas, kept in a
single monorepo so hackathon and prototype work does not scatter across many
small repositories.

> **Honest status:** this is an early prototype / concept monorepo. Nothing
> here is a live company, bank, exchange, or audited financial service. No
> product below claims real users, real funds, revenue, branches, or a
> completed security audit. Each folder states its own status.

## Products

| Folder | Product | Idea | Status |
| --- | --- | --- | --- |
| [`d1-guard/`](d1-guard/) | D1 Guard | Check a token/contract before signing: honeypot, liquidity, authority and web-risk warnings | Concept / prototype planning |
| [`d1mart/`](d1mart/) | D1Mart | Everyday goods/services paid with stablecoins via QR, with clear fee quotes | Testnet prototype: Pay Guard on Arbitrum Sepolia, 26 tests |
| [`d1-ai/`](d1-ai/) | D1 AI | AI agent help with user-approved spending limits and receipts | Concept / prototype planning |
| [`d1-finance/`](d1-finance/) | D1 Finance | Simple finance tools: budgets, payment records, fee transparency | Concept / prototype planning |
| [`d1-social/`](d1-social/) | D1 Social | Community and social features for D1 users | Concept / prototype planning |
| [`d1-analytics/`](d1-analytics/) | D1 Analytics | Clean, sourced market/product data with timestamps, no manipulated numbers | Concept / prototype planning |

## Principles

- **Safety first:** warn before signing; never ask for seed phrases or private keys.
- **Honest labels:** testnet, simulation, and inactive features are labelled as such.
- **Clear fees:** any fee is quoted up front with a user-approved maximum.
- **Proof over claims:** a feature is only described as working after it is tested.

## Repository layout

```text
D1-Group/
├── d1-guard/       # D1 Guard
├── d1mart/         # D1Mart
├── d1-ai/          # D1 AI
├── d1-finance/     # D1 Finance
├── d1-social/      # D1 Social
├── d1-analytics/   # D1 Analytics
└── docs/           # shared notes
```

## Documents

- [FAQ](FAQ.md)
- [Privacy Policy](PRIVACY.md)
- [Terms of Use](TERMS.md)

## License

MIT — see [LICENSE](LICENSE). © 2026 D1-Group contributors.
