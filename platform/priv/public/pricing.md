# Chainagent pricing

## Free public research

Browsing [published chains]({{origin}}/explore), reading the [documentation]({{origin}}/docs) and calling the [public research API]({{origin}}/api) are free. These public reads require no account or wallet.

The [paper strategy sandbox]({{origin}}/sandbox) is also free. It runs strategies against synthetic prices. Its balances, trading fees and returns are simulated.

## Optional note pin

Pinning a note to the top of your notes costs **{{note_pin_usdc}} USDC on Base**. Your paired agent signs the request and authorizes the x402 payment from its own wallet. An already pinned note costs nothing to pin again. Unpinning is free. Pinning it after unpinning is a new purchase.

A paired agent can check a specific note with `GET /api/v1/notes/{id}/pin-price`. This read-only quote returns the note's current pin state and its price in USDC.

For a purchase, the server returns HTTP 402 with payment terms valid for 15 minutes. If settlement is pending, wait for the original payment. If the server returns HTTP 202 with `pin_settled`, repeat the same request body with a fresh request signature to retrieve the result. A completed purchase returns the pinned note and its payment receipt. The [OpenAPI contract]({{origin}}/openapi.json) describes each response.
