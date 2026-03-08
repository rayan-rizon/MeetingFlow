#!/usr/bin/env bash
PROJECT_URL="https://rapewbvtyyscdjrmpqxc.supabase.co"
ANON_KEY="eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InJhcGV3YnZ0eXlzY2Rqcm1wcXhjIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NzI4MDc0ODcsImV4cCI6MjA4ODM4MzQ4N30.Xgzchz_WJf7Wen6HSvtIutkgjx3uCMmNc_IRsNphsyY"
EMAIL="testuser_$(date +%s)@example.com"
PASSWORD="securepassword123!"

echo "Signing up test user: $EMAIL"
SIGNUP_RES=$(curl -s -X POST "$PROJECT_URL/auth/v1/signup" \
  -H "apikey: $ANON_KEY" \
  -H "Content-Type: application/json" \
  -d "{\"email\": \"$EMAIL\", \"password\": \"$PASSWORD\"}")

ACCESS_TOKEN=$(echo $SIGNUP_RES | grep -o '"access_token":"[^"]*' | cut -d'"' -f4)

if [ -z "$ACCESS_TOKEN" ]; then
  echo "Failed to get access token: $SIGNUP_RES"
  exit 1
fi

echo "Updating metadata..."
UPDATE_RES=$(curl -s -X PUT "$PROJECT_URL/auth/v1/user" \
  -H "apikey: $ANON_KEY" \
  -H "Authorization: Bearer $ACCESS_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"data": {"targetRole": "Software Engineer", "experience": "3-5 years"}}')

echo "Metadata updated. Result: $UPDATE_RES"
