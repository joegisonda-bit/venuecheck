# Hearth

Broker-free apartments in New York City. Buildings and owners post directly, renters never pay a broker fee, and a public honor system removes fake listings.

## What's in it

- **Homes:** search by neighborhood, size and rent, on a map with price pins or as a list.
- **Fair price check:** every listing is compared with recent rents for similar homes; rents far below market are flagged as possible bait.
- **Recent rents and sales:** what similar homes actually went for.
- **Safety:** live NYPD crime complaint counts within half a mile of each neighborhood, from NYC Open Data.
- **Commute:** your weekly trips, estimated from every neighborhood, with a link to the real route in Google Maps.
- **Things to do:** parks, culture, food and nightlife, plus the subway lines serving each neighborhood.
- **Neighbors:** a board for questions, tips and roommate searches.
- **Report and trust:** one report per person per listing; three reports hide a listing until a moderator decides; every decision goes to a public ledger; posters of confirmed fakes are banned.
- **List your building:** owners, on-site managers and leasing offices only, with a BBL, HPD registration or ACRIS record for verification. The broker fee is fixed at $0 in the database.

## How it runs

It's a static site: `index.html` plus `config.js`. Any static host works (GitHub Pages, Netlify, Cloudflare Pages).

- **Backend:** Supabase (Postgres, email sign-in, row-level security). The schema is in `supabase/schema.sql`. Moderation runs only through database functions that check the caller is a moderator.
- **Map:** OpenStreetMap through Leaflet. The public OpenStreetMap tile server is for light use only; before real traffic, switch the tile URL in `index.html` to a provider such as MapTiler, Stadia or Mapbox.
- **Safety data:** NYPD Complaint Data, Current Year To Date (`5uac-w243`) on NYC Open Data, queried from the browser.

`config.js` holds the Supabase project URL and its publishable key. Both are meant to be public; the database rules protect the data. Never put a secret or service-role key there.

## Making someone a moderator

In the Supabase SQL editor:

```sql
update public.profiles set is_moderator = true
where id = (select id from auth.users where email = 'person@example.com');
```

## Still sample data

The recent-rents comparison and the price history use sample figures until enough leases close on Hearth. Replace them with real data (closed Hearth leases, NYC Department of Finance rolling sales) before relying on the price check.
