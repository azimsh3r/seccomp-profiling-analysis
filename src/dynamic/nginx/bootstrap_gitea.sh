#!/bin/bash

# Configuration
USER="string"
PASS="string_pass_123"
EMAIL="string@example.com"
ORG="string"
REPO="string"
TOKEN="f7ed2c9a1db603c8d46c6671e1e97ebd4e9a17fc"
GITEA_CMD="docker exec -u 1000 gitea /usr/local/bin/gitea"
API_URL="http://localhost:8080/api/v1"
AUTH_H="Authorization: token $TOKEN"

echo "--- 1. Resetting User & Token ---"
$GITEA_CMD admin user create --username "$USER" --password "$PASS" --email "$EMAIL" --admin --must-change-password=false || true
$GITEA_CMD admin user generate-access-token --username "$USER" --token-name "thesis" --scopes "all" || true
# Note: Since we can't easily force a specific hash via CLI 'generate', 
# ensure your Newman collection uses the token provided in the variable.

echo "--- 2. Creating Organization & Team ---"
$GITEA_CMD admin org create --name "$ORG"
$GITEA_CMD admin org add-team-member --org "$ORG" --team "Owners" --user "$USER"

echo "--- 3. Creating Repository ---"
$GITEA_CMD admin repo create --owner "$ORG" --name "$REPO"

echo "--- 4. Populating Data (Issues, Wiki, Labels) ---"

# Create a Label (Required for Label requests)
curl -s -X POST "$API_URL/repos/$ORG/$REPO/labels" -H "$AUTH_H" -H "Content-Type: application/json" \
     -d '{"name": "bug", "color": "#ee0701", "description": "Syscall Testing"}'

# Create a Milestone
curl -s -X POST "$API_URL/repos/$ORG/$REPO/milestones" -H "$AUTH_H" -H "Content-Type: application/json" \
     -d '{"title": "Thesis Milestone", "description": "Profiling Goal"}'

# Create an Issue (This will be ID 1)
curl -s -X POST "$API_URL/repos/$ORG/$REPO/issues" -H "$AUTH_H" -H "Content-Type: application/json" \
     -d '{"title": "Initial Issue", "body": "Testing syscalls", "assignee": "string"}'

# Create a Comment on Issue 1 (This will be ID 1)
curl -s -X POST "$API_URL/repos/$ORG/$REPO/issues/1/comments" -H "$AUTH_H" -H "Content-Type: application/json" \
     -d '{"body": "This is a comment for attachment testing."}'

# Create a Wiki Page
curl -s -X POST "$API_URL/repos/$ORG/$REPO/wiki/new" -H "$AUTH_H" -H "Content-Type: application/json" \
     -d '{"title": "Home", "content": "Wiki Content", "message": "init wiki"}'

# Create a Release (Required for Release/Asset requests)
curl -s -X POST "$API_URL/repos/$ORG/$REPO/releases" -H "$AUTH_H" -H "Content-Type: application/json" \
     -d '{"tag_name": "v1.0.0", "target_commitish": "main", "name": "v1.0.0", "body": "Release"}'

# Create a Webhook (Required for Hook requests)
curl -s -X POST "$API_URL/repos/$ORG/$REPO/hooks" -H "$AUTH_H" -H "Content-Type: application/json" \
     -d '{"type": "gitea", "config": {"url": "http://localhost:8080", "content_type": "json"}, "events": ["push"], "active": true}'

echo "--- 5. Generating a Dummy File for Attachments ---"
echo "Binary data for profiling" > dummy.txt

echo "--- Bootstrap Complete ---"