#!/bin/bash
# Enhanced Ubuntu Update Script v2.0
# Description: Comprehensive system maintenance with safety checks, logging, and Docker support
# Author: Bruce Mbudi
# Last Updated: 2025-12-06

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
LOG_DIR="/var/log/system-updates"
LOG_FILE="$LOG_DIR/update-$(date +%Y%m%d-%H%M%S).log"
MIN_DISK_SPACE_MB=500
BACKUP_DIR="/var/backups/apt-snapshots"

# Function to print colored output
print_status() {
    echo -e "${GREEN}[INFO]${NC} $1" | tee -a "$LOG_FILE"
}

print_warning() {
    echo -e "${YELLOW}[WARN]${NC} $1" | tee -a "$LOG_FILE"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1" | tee -a "$LOG_FILE"
}

print_section() {
    echo -e "\n${BLUE}=== $1 ===${NC}\n" | tee -a "$LOG_FILE"
}

# Initialize logging
init_logging() {
    if [ ! -d "$LOG_DIR" ]; then
        sudo mkdir -p "$LOG_DIR"
        sudo chown $USER:$USER "$LOG_DIR"
    fi
    
    echo "System Update Log - $(date)" > "$LOG_FILE"
    echo "User: $USER" >> "$LOG_FILE"
    echo "Hostname: $(hostname)" >> "$LOG_FILE"
    echo "-------------------------------------------" >> "$LOG_FILE"
    print_status "Logging to: $LOG_FILE"
}

# Check if running as root
check_root() {
    if [ "$EUID" -eq 0 ]; then
        print_warning "Please don't run this script as root. It will use sudo when needed."
        exit 1
    fi
}

# Check if sudo is available
check_sudo() {
    if ! command -v sudo &> /dev/null; then
        print_error "sudo is not installed. Please install it first."
        exit 1
    fi
    
    # Check if user has sudo privileges
    if ! sudo -n true 2>/dev/null; then
        print_status "Verifying sudo access..."
        sudo -v
    fi
}

# Check network connectivity
check_network() {
    print_section "Network Check"
    
    # Check internet connectivity
    if ! ping -c 2 -W 3 8.8.8.8 &> /dev/null; then
        print_error "No internet connection detected"
        return 1
    fi
    
    # Check DNS resolution
    if ! ping -c 1 -W 3 archive.ubuntu.com &> /dev/null; then
        print_warning "DNS resolution may have issues"
    fi
    
    print_status "Network connectivity verified"
    return 0
}

# Check disk space
check_disk_space() {
    print_section "Disk Space Check"
    
    local available=$(df / | awk 'NR==2 {print $4}')
    local available_mb=$((available / 1024))
    local available_gb=$((available_mb / 1024))
    
    if [ "$available_mb" -lt "$MIN_DISK_SPACE_MB" ]; then
        print_error "Insufficient disk space: ${available_mb}MB available, ${MIN_DISK_SPACE_MB}MB required"
        return 1
    fi
    
    print_status "Disk space check passed (${available_gb}GB / ${available_mb}MB available)"
    
    # Show disk usage summary
    echo ""
    df -h / /home 2>/dev/null | grep -v "Filesystem" | awk '{print "  " $6 ": " $3 " used, " $4 " available (" $5 " used)"}'
    echo ""
    
    return 0
}

# Check for held packages
check_held_packages() {
    print_section "Package Hold Check"
    
    local held=$(dpkg --get-selections | grep hold | wc -l)
    if [ "$held" -gt 0 ]; then
        print_warning "Found $held held packages:"
        dpkg --get-selections | grep hold | while read pkg status; do
            echo "  - $pkg"
        done
        echo ""
    else
        print_status "No packages are on hold"
    fi
}

# Backup package state
backup_package_state() {
    print_section "Backing Up Package State"
    
    if [ ! -d "$BACKUP_DIR" ]; then
        sudo mkdir -p "$BACKUP_DIR"
    fi
    
    local backup_file="$BACKUP_DIR/packages-$(date +%Y%m%d-%H%M%S).txt"
    dpkg --get-selections > "$backup_file" 2>/dev/null
    
    if [ -f "$backup_file" ]; then
        print_status "Package state backed up to: $backup_file"
        
        # Keep only last 5 backups
        ls -t "$BACKUP_DIR"/packages-*.txt 2>/dev/null | tail -n +6 | xargs -r rm
    fi
}

# Main update function
update_system() {
    print_section "System Update"
    
    # Update package lists
    print_status "Updating package lists..."
    if sudo apt update 2>&1 | tee -a "$LOG_FILE"; then
        print_status "Package lists updated successfully"
    else
        print_error "Failed to update package lists"
        return 1
    fi
    
    # Check for upgradable packages
    upgradable=$(apt list --upgradable 2>/dev/null | grep -v "Listing" | wc -l)
    
    if [ "$upgradable" -eq 0 ]; then
        print_status "No packages to upgrade"
        return 0
    fi
    
    print_status "Found $upgradable packages to upgrade"
    echo ""
    
    # Show upgradable packages
    print_status "Upgradable packages:"
    apt list --upgradable 2>/dev/null | grep -v "Listing" | head -20
    if [ "$upgradable" -gt 20 ]; then
        echo "  ... and $((upgradable - 20)) more"
    fi
    echo ""
    
    # Upgrade packages
    print_status "Upgrading packages..."
    if sudo apt upgrade -y 2>&1 | tee -a "$LOG_FILE"; then
        print_status "Packages upgraded successfully"
    else
        print_error "Failed to upgrade packages"
        return 1
    fi
    
    # Full upgrade
    print_status "Performing full upgrade..."
    sudo apt full-upgrade -y 2>&1 | tee -a "$LOG_FILE"
    
    # Clean up
    print_section "Cleanup"
    print_status "Removing unnecessary packages..."
    sudo apt autoremove -y 2>&1 | tee -a "$LOG_FILE"
    
    print_status "Cleaning package cache..."
    sudo apt autoclean 2>&1 | tee -a "$LOG_FILE"
    
    return 0
}

# Update Docker containers
update_docker_containers() {
    if ! command -v docker &> /dev/null; then
        return 0
    fi
    
    print_section "Docker Container Updates"
    
    # Check if Docker daemon is running
    if ! sudo docker info &> /dev/null; then
        print_warning "Docker daemon is not running"
        return 0
    fi
    
    # Count running containers
    local running=$(sudo docker ps -q | wc -l)
    print_status "Found $running running Docker container(s)"
    
    read -p "Would you like to update Docker images? (y/N): " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        print_status "Skipping Docker updates"
        return 0
    fi
    
    print_status "Pulling latest images for running containers..."
    
    # Get list of images from running containers
    local images=$(sudo docker ps --format "{{.Image}}" | sort -u)
    
    if [ -z "$images" ]; then
        print_status "No running containers to update"
        return 0
    fi
    
    echo "$images" | while read image; do
        print_status "Pulling $image..."
        sudo docker pull "$image" 2>&1 | tee -a "$LOG_FILE"
    done
    
    print_warning "Note: You'll need to restart containers to use updated images"
    echo "  Use: docker-compose down && docker-compose up -d"
    echo ""
}

# Check for reboot requirement
check_reboot() {
    print_section "Reboot Check"
    
    if [ -f /var/run/reboot-required ]; then
        print_warning "System reboot required!"
        echo ""
        echo "The following packages require a reboot:"
        cat /var/run/reboot-required.pkgs 2>/dev/null | sed 's/^/  - /' || echo "  Unknown"
        echo ""
        
        read -p "Would you like to reboot now? (y/N): " -n 1 -r
        echo
        if [[ $REPLY =~ ^[Yy]$ ]]; then
            print_status "Rebooting system in 5 seconds..."
            print_status "Press Ctrl+C to cancel"
            sleep 5
            sudo reboot
        else
            print_warning "Please remember to reboot later"
        fi
    else
        print_status "No reboot required"
    fi
}

# Display summary
display_summary() {
    print_section "Update Summary"
    
    echo "Update completed at: $(date)"
    echo "Log file: $LOG_FILE"
    
    # Kernel version
    echo "Current kernel: $(uname -r)"
    
    # System uptime
    echo "System uptime: $(uptime -p)"
    
    echo ""
}

# Main execution
main() {
    echo "==========================================="
    echo "    Ubuntu System Update Script v2.0"
    echo "==========================================="
    echo ""
    
    # Initialize
    init_logging
    check_root
    check_sudo
    
    # Pre-flight checks
    if ! check_network; then
        print_error "Network check failed. Cannot proceed."
        exit 1
    fi
    
    if ! check_disk_space; then
        print_error "Disk space check failed. Please free up space before updating."
        exit 1
    fi
    
    check_held_packages
    
    # Confirm before proceeding
    echo ""
    read -p "Do you want to continue with system update? (y/N): " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        print_status "Update cancelled"
        exit 0
    fi
    
    # Backup current state
    backup_package_state
    
    # Run the update
    if update_system; then
        print_status "System update completed successfully!"
        
        # Optional Docker updates
        update_docker_containers
        
        # Check for reboot
        check_reboot
        
        # Display summary
        display_summary
        
        print_status "All operations completed successfully!"
    else
        print_error "Update failed. Check log file: $LOG_FILE"
        exit 1
    fi
}

# Run main function
main
