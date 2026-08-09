import { Sparkles, Zap, Star } from "lucide-react";
import React from "react";

export type PlanData = {
  id: string;
  name: string;
  badge: string | null;
  description: string;
  featured: boolean;
  color: "slate" | "ember" | "amber" | "cyan" | "emerald";
  icon: React.ReactNode;
  features: { label: string; included: boolean }[];
  cta: string;
  ctaPlan: string;
};

export const UI_PLANS: Record<string, Omit<PlanData, 'id' | 'name'>> = {
  free: {
    badge: null,
    description: "For testing out the basic capabilities.",
    featured: false,
    color: "slate",
    icon: <Zap className="h-5 w-5" />,
    features: [
      { label: "Basic functionality", included: true },
      { label: "Limited support", included: true },
    ],
    cta: "Sign up for Free",
    ctaPlan: "free",
  },
  starter: {
    badge: null,
    description: "A minimal package designed to let you dip your toes in before committing.",
    featured: false,
    color: "slate",
    icon: <Zap className="h-5 w-5" />,
    features: [
      { label: "Fast streaming AI model", included: true },
      { label: "10 languages supported", included: true },
      { label: "600 AI credits / mo", included: true },
      { label: "300 min runtime / mo", included: true },
      { label: "5s regeneration cooldown", included: true },
      { label: "7-day session archive", included: true },
      { label: "Email support", included: true },
      { label: "Screen capture", included: false },
      { label: "Performance analytics", included: false },
      { label: "Team sharing", included: false },
    ],
    cta: "Start with Starter",
    ctaPlan: "starter",
  },
  pro: {
    badge: "Most Popular",
    description: "The ideal balance of credits and features for everyday professionals.",
    featured: true,
    color: "ember",
    icon: <Star className="h-5 w-5" />,
    features: [
      { label: "Fast + advanced AI models", included: true },
      { label: "15+ languages supported", included: true },
      { label: "3,000 AI credits / mo", included: true },
      { label: "900 min runtime / mo", included: true },
      { label: "3s regeneration cooldown", included: true },
      { label: "30-day session archive", included: true },
      { label: "Priority support", included: true },
      { label: "Screen capture support", included: true },
      { label: "Performance analytics", included: true },
      { label: "Team sharing", included: false },
    ],
    cta: "Go Professional",
    ctaPlan: "pro",
  },
  unlimited: {
    badge: "Power Users",
    description: "Maximum intelligence credits and runtime for power users who need it all.",
    featured: false,
    color: "amber",
    icon: <Sparkles className="h-5 w-5" />,
    features: [
      { label: "Fast + advanced AI models", included: true },
      { label: "15+ languages supported", included: true },
      { label: "7,000 AI credits / mo", included: true },
      { label: "1,200 min runtime / mo", included: true },
      { label: "2s regeneration cooldown", included: true },
      { label: "Unlimited session archive", included: true },
      { label: "Dedicated support", included: true },
      { label: "Unlimited screen captures", included: true },
      { label: "Advanced analytics", included: true },
      { label: "Priority support", included: true },
    ],
    cta: "Go Unlimited",
    ctaPlan: "unlimited",
  },
};
