#!/bin/bash

# GitHub Classroom Re-invitation Script (Generic Version)
# This script reads configuration from course-config.yml and can be used
# by any instructor for their GitHub Classroom assignments.

# Usage: ./reinvite.sh -a <assignment_number> [-s <student_username>] [--dry-run] [--config <config_file>]

# Default values
ASSIGNMENT_NUM=""
STUDENT_USERNAME=""
DRY_RUN=false
CONFIG_FILE="course-config.yml"

# Values read from config (will be set by parse_config function)
ORG_NAME=""
SEMESTER=""
REPO_PREFIX=""
REPO_SEPARATOR=""

# Tracking counters for summary statistics
REPOS_PROCESSED=0
PENDING_INVITES_FOUND=0
INVITES_RECREATED=0
MISSING_INVITES_FIXED=0
ALREADY_COLLABORATORS=0
ERRORS=0

# Function to display usage
usage() {
    echo "Usage: $0 -a <assignment_number> [-s <student_username>] [--dry-run] [--config <config_file>]"
    echo ""
    echo "Options:"
    echo "  -a <assignment_number>  Assignment number (required, e.g., 1, 2, 3)"
    echo "  -s <student_username>   Reinvite only this specific student (optional)"
    echo "  --config <config_file>  Path to configuration file (default: course-config.yml)"
    echo "  --dry-run              Show what would be done without making changes"
    echo "  --help                 Show this help message"
    echo ""
    echo "Examples:"
    echo "  $0 -a 2                           # Reinvite all students for assignment 2"
    echo "  $0 -a 3 -s john_doe               # Reinvite only john_doe for assignment 3"
    echo "  $0 -a 2 --dry-run                 # Test run without making changes"
    echo "  $0 -a 1 --config my-course.yml    # Use custom config file"
    exit 1
}

# Function to check if required tools are installed
check_dependencies() {
    local missing_tools=()
    
    if ! command -v gh &> /dev/null; then
        missing_tools+=("gh (GitHub CLI)")
    fi
    
    if ! command -v yq &> /dev/null; then
        missing_tools+=("yq (YAML processor)")
    fi
    
    if [ ${#missing_tools[@]} -gt 0 ]; then
        echo "Error: Missing required tools:"
        for tool in "${missing_tools[@]}"; do
            echo "  - $tool"
        done
        echo ""
        echo "Installation instructions:"
        echo "  GitHub CLI: https://cli.github.com/"
        echo "  yq: https://github.com/mikefarah/yq#install"
        exit 1
    fi
}

# Function to parse configuration file
parse_config() {
    if [ ! -f "$CONFIG_FILE" ]; then
        echo "Error: Configuration file '$CONFIG_FILE' not found."
        echo ""
        echo "Please create a configuration file or specify an existing one with --config"
        echo "See course-config.yml for a template."
        exit 1
    fi
    
    echo "Reading configuration from: $CONFIG_FILE"
    
    # Read configuration using yq
    ORG_NAME=$(yq eval '.course.organization' "$CONFIG_FILE")
    SEMESTER=$(yq eval '.course.semester' "$CONFIG_FILE")
    REPO_PREFIX=$(yq eval '.repository.prefix // "homework"' "$CONFIG_FILE")
    REPO_SEPARATOR=$(yq eval '.repository.separator // "-"' "$CONFIG_FILE")
    
    # Validate required fields
    if [ "$ORG_NAME" = "null" ] || [ -z "$ORG_NAME" ]; then
        echo "Error: Missing required field 'course.organization' in config file"
        exit 1
    fi
    
    if [ "$SEMESTER" = "null" ] || [ -z "$SEMESTER" ]; then
        echo "Error: Missing required field 'course.semester' in config file"
        exit 1
    fi
    
    # Check if assignment exists in config
    local assignment_exists
    assignment_exists=$(yq eval ".assignments[] | select(.number == $ASSIGNMENT_NUM) | .number" "$CONFIG_FILE")
    
    if [ "$assignment_exists" = "null" ] || [ -z "$assignment_exists" ]; then
        echo "Warning: Assignment $ASSIGNMENT_NUM not found in configuration file"
        echo "Proceeding anyway, but make sure the assignment repositories exist"
    fi
    
    echo "Configuration loaded:"
    echo "  Organization: $ORG_NAME"
    echo "  Semester: $SEMESTER"
    echo "  Repository pattern: ${REPO_PREFIX}${REPO_SEPARATOR}{number}${REPO_SEPARATOR}${SEMESTER}${REPO_SEPARATOR}{username}"
}

# Parse command line arguments
while getopts "a:s:c:-:" opt; do
    case $opt in
        a)
            ASSIGNMENT_NUM="$OPTARG"
            ;;
        s)
            STUDENT_USERNAME="$OPTARG"
            ;;
        c)
            CONFIG_FILE="$OPTARG"
            ;;
        -)
            case "${OPTARG}" in
                help)
                    usage
                    ;;
                dry-run)
                    DRY_RUN=true
                    ;;
                config)
                    CONFIG_FILE="${!OPTIND}"; OPTIND=$(( $OPTIND + 1 ))
                    ;;
                config=*)
                    CONFIG_FILE="${OPTARG#*=}"
                    ;;
                *)
                    echo "Unknown option --${OPTARG}"
                    usage
                    ;;
            esac
            ;;
        \?)
            echo "Invalid option: -$OPTARG"
            usage
            ;;
        :)
            echo "Option -$OPTARG requires an argument."
            usage
            ;;
    esac
done

# Check if assignment number is provided
if [ -z "$ASSIGNMENT_NUM" ]; then
    echo "Error: Assignment number is required."
    echo ""
    usage
fi

# Validate assignment number is numeric
if ! [[ "$ASSIGNMENT_NUM" =~ ^[0-9]+$ ]]; then
    echo "Error: Assignment number must be numeric."
    exit 1
fi

# Check dependencies
check_dependencies

# Parse configuration
parse_config

# Set assignment repo prefix
PREFIX="${REPO_PREFIX}${REPO_SEPARATOR}${ASSIGNMENT_NUM}${REPO_SEPARATOR}${SEMESTER}"

echo ""
echo "Organization: $ORG_NAME"
echo "Assignment prefix: $PREFIX"
if [ "$DRY_RUN" = true ]; then
    echo "🧪 DRY RUN MODE - No changes will be made"
fi
if [ -n "$STUDENT_USERNAME" ]; then
    echo "Target student: $STUDENT_USERNAME"
    echo ""
else
    echo "Processing all students"
    echo ""
fi

# Function to process a single repository
process_repo() {
    local repo_name="$1"
    local full_repo_name="$ORG_NAME/$repo_name"
    
    # Extract student username from repo name
    # Repo format: {prefix}-{num}-{semester}-{username}
    local student_username="${repo_name#$PREFIX$REPO_SEPARATOR}"
    
    echo "Processing repository: $repo_name (student: $student_username)"
    REPOS_PROCESSED=$((REPOS_PROCESSED + 1))
    
    # Check if student is already a collaborator
    local is_collaborator=false
    if gh api "repos/$full_repo_name/collaborators/$student_username" --silent 2>/dev/null; then
        echo "  -> Student $student_username is already a collaborator"
        ALREADY_COLLABORATORS=$((ALREADY_COLLABORATORS + 1))
        is_collaborator=true
        echo ""
        return 0
    fi
    
    echo "  -> Student $student_username is not a collaborator, checking for pending invites..."
    
    # Get pending invitations for this student
    local invite_id=""
    invite_id=$(gh api "repos/$full_repo_name/invitations" --jq ".[] | select(.invitee.login == \"$student_username\") | .id" 2>/dev/null)
    
    # Delete pending invite if it exists
    if [ -n "$invite_id" ]; then
        echo "  -> Found pending invitation for user: $student_username (ID: $invite_id)"
        PENDING_INVITES_FOUND=$((PENDING_INVITES_FOUND + 1))
        
        if [ "$DRY_RUN" = true ]; then
            echo "  -> [DRY RUN] Would delete invitation ID $invite_id"
        else
            echo "  -> Deleting invitation ID $invite_id..."
            if gh api "repos/$full_repo_name/invitations/$invite_id" -X DELETE --silent; then
                echo "  -> Successfully deleted invitation"
            else
                echo "  -> Failed to delete invitation ID $invite_id"
                ERRORS=$((ERRORS + 1))
                echo ""
                return 1
            fi
        fi
    else
        echo "  -> No pending invites found for $student_username"
        MISSING_INVITES_FIXED=$((MISSING_INVITES_FIXED + 1))
    fi
    
    # Create new invitation
    if [ "$DRY_RUN" = true ]; then
        echo "  -> [DRY RUN] Would create new invitation for user: $student_username"
        if [ -n "$invite_id" ]; then
            INVITES_RECREATED=$((INVITES_RECREATED + 1))
        fi
    else
        echo "  -> Creating invitation for user: $student_username"
        if gh api "repos/$full_repo_name/collaborators/$student_username" -X PUT -f permission=write --silent; then
            echo "  -> Successfully invited $student_username"
            if [ -n "$invite_id" ]; then
                INVITES_RECREATED=$((INVITES_RECREATED + 1))
            fi
        else
            echo "  -> Failed to invite $student_username"
            ERRORS=$((ERRORS + 1))
            echo ""
            return 1
        fi
    fi
    
    echo ""
}

# If a specific student is provided, process only their repository
if [ -n "$STUDENT_USERNAME" ]; then
    student_repo="$PREFIX$REPO_SEPARATOR$STUDENT_USERNAME"
    
    # Check if the student's repository exists
    if gh repo view "$ORG_NAME/$student_repo" &>/dev/null; then
        echo "Found repository for student: $student_repo"
        process_repo "$student_repo"
    else
        echo "Error: Repository '$student_repo' not found in organization '$ORG_NAME'"
        echo "Make sure the student username is correct and the repository exists."
        echo ""
        echo "Expected repository name: $student_repo"
        echo "Organization: $ORG_NAME"
        exit 1
    fi
else
    # Process all repositories matching the prefix
    echo "Finding repositories starting with $PREFIX..."
    
    # Find all repositories in the organization that begin with the prefix
    matching_repos=$(gh repo list "$ORG_NAME" --limit 1000 --json name --jq '.[].name' | grep "^$PREFIX")
    
    if [ -z "$matching_repos" ]; then
        echo "No repositories found beginning with $PREFIX in organization $ORG_NAME"
        echo ""
        echo "Expected pattern: $PREFIX$REPO_SEPARATOR{username}"
        echo "Check your configuration file and repository naming convention."
        exit 0
    fi
    
    echo "Found matching repositories:"
    echo "$matching_repos"
    echo ""
    
    # Process each matching repository - Use process substitution to maintain variable scope
    while read repo_name; do
        process_repo "$repo_name"
    done < <(echo "$matching_repos")
fi

if [ "$DRY_RUN" = true ]; then
    echo "🧪 Dry run completed. No actual changes were made."
else
    echo "Done processing repositories."
fi

echo ""
echo "📊 SUMMARY STATISTICS:"
echo "======================"
echo "Repositories processed: $REPOS_PROCESSED"
echo "Already collaborators: $ALREADY_COLLABORATORS"
echo "Pending invites found: $PENDING_INVITES_FOUND"
echo "Invites recreated: $INVITES_RECREATED"
echo "Missing invites fixed: $MISSING_INVITES_FIXED"
echo "Errors encountered: $ERRORS"

# Calculate approximate API calls made
if [ "$DRY_RUN" = false ]; then
    # API call breakdown:
    # 1 collaborator check per repo + additional calls as needed
    API_CALLS=$REPOS_PROCESSED  # 1 collaborator check per repo
    API_CALLS=$((API_CALLS + REPOS_PROCESSED - ALREADY_COLLABORATORS))  # 1 invitation list check for non-collaborators
    API_CALLS=$((API_CALLS + PENDING_INVITES_FOUND))  # 1 delete per pending invite
    API_CALLS=$((API_CALLS + INVITES_RECREATED + MISSING_INVITES_FIXED))  # 1 invite per student needing access
    echo "Approximate API calls made: $API_CALLS"
    echo "  - $REPOS_PROCESSED collaborator checks"
    echo "  - $((REPOS_PROCESSED - ALREADY_COLLABORATORS)) invitation list checks"
    echo "  - $PENDING_INVITES_FOUND invitation deletions"
    echo "  - $((INVITES_RECREATED + MISSING_INVITES_FIXED)) new invitations"
    
    # Estimate for large courses
    if [ $REPOS_PROCESSED -gt 50 ]; then
        # Add safety checks for division by zero and empty variables
        if [ ${REPOS_PROCESSED:-0} -gt 0 ]; then
            NON_COLLABORATOR_RATIO=$(( 100 * (${REPOS_PROCESSED:-0} - ${ALREADY_COLLABORATORS:-0}) / ${REPOS_PROCESSED:-1} ))
            ESTIMATED_CALLS=$(( 400 + 400 * ${NON_COLLABORATOR_RATIO:-0} / 100 * 3 ))
            echo "Estimated for 400 repos (~${NON_COLLABORATOR_RATIO}% need invites): ${ESTIMATED_CALLS} calls max"
        else
            echo "Estimated for 400 repos: Unable to calculate (insufficient data)"
        fi
    fi
fi

if [ $ERRORS -gt 0 ]; then
    echo "⚠️  Some errors occurred. Check the logs above."
    exit 1
fi
