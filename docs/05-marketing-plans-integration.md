# Marketing Plans Integration

## Overview

The `web/lib/marketing-plans.ts` module provides server-side data fetching for subscription plans displayed on the landing and pricing pages.

## Features

- **Supabase Integration**: Fetches active subscription plans from the `subscription_plans` table
- **Price Normalization**: Handles flexible price field mapping and currency conversion 
- **Fallback Handling**: Returns hardcoded defaults if Supabase query fails
- **USD Formatting**: Automatically formats prices using Intl.NumberFormat
- **Type Safety**: Full TypeScript support with MarketingPlan exported type

## Usage

### In Pages

```typescript
import { getMarketingPlans } from "@/lib/marketing-plans";

export default async function PricingPage() {
  const plans = await getMarketingPlans();
  return <MarketingShell plans={plans} />;
}
```

### Pricing Data Structure

Each plan includes:
- `id`: Unique identifier (starter, pro, unlimited)
- `name`: Display name
- `description`: Short plan description
- `priceLabel`: Formatted USD price
- `billingLabel`: Billing frequency
- `highlights`: Array of plan benefits
- `featured`: Boolean flag for recommended plan

## Database Schema

The integration queries the `subscription_plans` table with columns:
- `id` (TEXT, PRIMARY KEY)
- `name` (TEXT, nullable)
- `description` (TEXT, nullable)
- `sort_order` (INTEGER, nullable)
- `price_monthly` (NUMERIC, nullable)
- `price_usd` (NUMERIC, nullable)
- `price` (NUMERIC, nullable)
- `is_active` (BOOLEAN, filtered)

## Price Field Priority

The function prioritizes price fields in this order:
1. `price_monthly` - Primary source
2. `price_usd` - Secondary fallback
3. `price` - Tertiary fallback

This flexibility allows for database schema variations across environments.

## Fallback Plans

If Supabase is unavailable or returns no active plans, the function returns hardcoded defaults:
- **Starter**: $9.99/month - Entry-level for weekly usage
- **Pro**: $14.99/month - Recommended for daily professionals  
- **Unlimited**: $19.99/month - Highest allowance for intensive usage

## Error Handling

The function implements graceful error handling:
- Catches network failures and returns fallback plans
- Handles missing or null price fields with "See dashboard" label
- Provides default descriptions if database values are empty
- Never throws—always returns an array of plans

## Integration Points

- **HomePage** (`web/app/page.tsx`): Displays plans in hero section
- **PricingPage** (`web/app/pricing/page.tsx`): Full pricing page with CTA variants
- **MarketingShell** (`web/components/marketing/marketing-shell.tsx`): Renders pricing cards

## Testing

The implementation was verified through:
- Production build compilation (zero TypeScript errors)
- Supabase table structure validation
- Price normalization logic verification
- Fallback behavior confirmation

## RLS Policies

The `subscription_plans` table has Row Level Security enabled with a policy allowing public read access for marketing display purposes:

```sql
CREATE POLICY "Plans are publicly readable" 
  ON public.subscription_plans 
  FOR SELECT 
  TO public 
  USING (true);
```

This ensures the landing page can fetch plan data without authentication.
