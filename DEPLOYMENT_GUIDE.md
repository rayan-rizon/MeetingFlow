# Deployment Guide: Landing Page & Marketing Plans

## Overview

This guide covers the deployment of landing page optimizations and server-side marketing plans integration to production.

## Pre-Deployment Verification

Run the integration test to ensure everything is ready:

```bash
bash test-integration.sh
```

Expected output: All checks should pass ✅

## What Was Changed

### 1. Landing Page Optimizations
- Copy reduced by 50-70% across all sections
- Layout spacing tightened for improved visual hierarchy
- Scroll-triggered animations with staggered reveals added
- Hover effects enhanced with smooth transitions
- Button sizing and typography refined

**Files modified**:
- `web/app/globals.css` - Animation utilities and keyframes
- `web/components/marketing/marketing-shell.tsx` - Layout and animations
- `web/lib/marketing.ts` - Streamlined copy

### 2. Marketing Plans Integration
- Server-side Supabase integration for subscription plans
- Automatic USD price formatting
- Flexible price field mapping
- Comprehensive error handling with fallback plans
- Type-safe integration across components

**Files created**:
- `web/lib/marketing-plans.ts` - Core data fetching module
- `docs/05-marketing-plans-integration.md` - Technical documentation

**Files modified**:
- `web/app/page.tsx` - Integrated plan fetching
- `web/app/pricing/page.tsx` - Integrated plan fetching
- `web/components/marketing/marketing-shell.tsx` - Fixed type compatibility

## Deployment Steps

### Step 1: Environment Configuration

Ensure production environment has:

```bash
NEXT_PUBLIC_SUPABASE_URL=https://rapewbvtyyscdjrmpqxc.supabase.co
NEXT_PUBLIC_SUPABASE_ANON_KEY=<your-production-key>
NEXT_PUBLIC_SITE_URL=<your-production-url>
```

### Step 2: Database Setup

Verify Supabase `subscription_plans` table exists with:

```sql
-- Verify table structure
SELECT * FROM public.subscription_plans WHERE is_active = true;

-- Verify RLS policy
SELECT * FROM pg_policies WHERE tablename = 'subscription_plans';
```

Expected rows: At least 3 (starter, pro, unlimited)

### Step 3: Deploy

```bash
# Build production bundle
cd web
npm run build

# Verify build success
echo $?  # Should print 0

# Deploy .next folder and package files to your hosting
# (Vercel, railway.app, etc.)
```

### Step 4: Post-Deployment Verification

```bash
# Test homepage loads
curl -s https://your-domain.com | grep -i "meeting flow" > /dev/null && echo "✅ Homepage loads"

# Test pricing page loads
curl -s https://your-domain.com/pricing | grep -i "pricing\|plan" > /dev/null && echo "✅ Pricing page loads"

# Monitor application logs for Supabase connection errors
tail -f /var/log/your-app/app.log | grep -i "supabase\|error"
```

## Rollback Procedure

If issues occur:

```bash
# Revert to previous version
git revert <commit-hash>

# Rebuild and redeploy
cd web && npm run build

# Redeploy previous version
```

## Monitoring & Metrics

### Key Metrics to Track

1. **Conversion Rate**: Compare signup conversion before/after
2. **Page Load Time**: Monitor homepage and pricing page performance
3. **API Errors**: Watch for Supabase connection failures
4. **User Engagement**: Track scroll depth to see if animations increase engagement

### Alert Conditions

Set up alerts for:

```
- Supabase connection errors > 1% of requests
- Page load time > 3s
- 5xx server errors > 0.1%
- Marketing plans query timeout > 1s
```

## Troubleshooting

### Issue: "Cannot find module @/lib/marketing-plans"

**Solution**: Ensure path aliases in `tsconfig.json` are correct:
```json
{
  "compilerOptions": {
    "paths": {
      "@/*": ["./*"]
    }
  }
}
```

### Issue: Pricing plans not displaying

**Checklist**:
- [ ] Supabase connection is working
- [ ] `subscription_plans` table has `is_active = true` rows
- [ ] RLS policy allows public SELECT
- [ ] `NEXT_PUBLIC_SUPABASE_ANON_KEY` is set correctly

**Debug**: Check browser console for errors, check server logs for Supabase errors

### Issue: Animations not smooth

**Solution**:
- Clear browser cache (Ctrl+Shift+Del)
- Check GPU acceleration in DevTools > Performance
- Verify CSS animations compiled to `.next/static/css/`

## Performance Optimization

### Caching Strategy

```
Static pages: Cache 1 year in CDN (if plan data is stable)
Dynamic pages: Cache 1 hour
Marketing plans API: Cache 5 minutes (with revalidation)
```

### Image Optimization

Landing page images should use Next.js `<Image>` component:

```tsx
import Image from 'next/image';

export function HeroImage() {
  return (
    <Image
      src="/hero.webp"
      alt="Meeting Flow"
      width={1200}
      height={600}
      priority
    />
  );
}
```

## Support

For issues during deployment:

1. Check [IMPLEMENTATION_GUIDE.md](IMPLEMENTATION_GUIDE.md) for architecture details
2. Review [docs/05-marketing-plans-integration.md](docs/05-marketing-plans-integration.md) for API details
3. Check [VERIFICATION.md](VERIFICATION.md) for test results
4. Review git history: `git log --oneline -10`

## Post-Deployment Checklist

- [ ] Build completes without errors
- [ ] Homepage loads in < 3s
- [ ] Pricing page loads in < 3s  
- [ ] Pricing cards display correct plans
- [ ] Animations smooth on typical device
- [ ] Mobile responsive (test on iPhone/Android)
- [ ] SEO metadata present (meta tags, Open Graph)
- [ ] Analytics tracking active
- [ ] Error monitoring (Sentry/similar) active
- [ ] Database fallback plans working if Supabase down

---

**Status**: Ready for production deployment ✅
