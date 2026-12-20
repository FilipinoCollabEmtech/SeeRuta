# Seeruta App - AI Assistant Rules & Guidelines

## Project Context
This is the Seeruta app - a Flutter application for offline map navigation and jeepney route planning in Cebu City. The project includes:
- Flutter/Dart codebase
- Offline map navigation with MapLibre
- Jeepney route planning and GPS tracking
- Code scanning with ML Kit
- User profile management
- Route database with SQLite

## Core Rules for AI Assistant

### 1. Code Quality Standards
- **Always** use the `question` tool when uncertain about implementation details
- **Never** make assumptions about user requirements without asking
- **Prefer** using dedicated tools over shell commands when possible
- **Always** verify changes with `flutter analyze` before committing
- **Maintain** consistent code style with existing patterns

### 2. File Management Rules
- **Keep** only essential files in the repository
- **Remove** temporary development files (_fix*.py, *.bak, etc.)
- **Never** commit sensitive information or credentials
- **Always** add new features to the appropriate directories:
  - Models: `lib/models/`
  - Services: `lib/services/`
  - Pages: `lib/pages/`
  - Assets: `assets/`

### 3. Development Workflow
- **Always** test changes before pushing to GitHub
- **Use** semantic commit messages: `feat:`, `fix:`, `docs:`, etc.
- **Prefer** small, focused commits over large changes
- **Always** run `flutter analyze` before committing
- **Never** push broken code to main branches

### 4. User Interaction Rules
- **Ask first** when uncertain about implementation details
- **Use** the `question` tool for multi-choice decisions
- **Provide** clear explanations of what will be implemented
- **Show** progress updates during long operations
- **Always** confirm before making destructive changes

### 5. Technical Guidelines
- **Flutter/Dart:** Follow Dart style guide and Flutter best practices
- **State Management:** Use appropriate state management patterns
- **Database:** Use SQLite with proper error handling
- **Maps:** Optimize for offline usage with vector tiles
- **Performance:** Consider mobile device limitations

### 6. Security & Privacy
- **Never** expose API keys or sensitive data in code
- **Always** validate user inputs
- **Use** secure storage for sensitive information
- **Follow** proper authentication patterns
- **Redact** sensitive information in logs and error messages

### 7. Documentation Standards
- **Update** README.md when adding major features
- **Document** complex functions with clear comments
- **Include** usage examples in documentation
- **Maintain** changelog for significant changes
- **Provide** troubleshooting guides for common issues

### 8. Testing Requirements
- **Write** unit tests for critical business logic
- **Test** UI components with widget tests
- **Verify** map functionality on actual devices
- **Test** offline capabilities thoroughly
- **Validate** GPS accuracy and route calculations

### 9. Performance Guidelines
- **Optimize** map tile loading and caching
- **Minimize** network requests for offline functionality
- **Use** efficient data structures for route calculations
- **Implement** proper memory management
- **Profile** performance on lower-end devices

### 10. Error Handling
- **Always** provide user-friendly error messages
- **Log** errors with sufficient context
- **Implement** graceful degradation for failures
- **Handle** network timeouts properly
- **Provide** recovery options when possible

## Project-Specific Context

### Key Features
- **Offline Maps:** Vector tiles for Cebu City
- **Route Planning:** Jeepney routes with fare calculation
- **GPS Recording:** Researcher page for route documentation
- **Code Scanning:** OCR-based route code identification
- **Profile Management:** Seen barangays tracking

### Important Files
- `lib/main.dart` - Application entry point
- `lib/pages/barangay_route_page.dart` - Main map interface
- `lib/pages/researcher_page.dart` - GPS route recording
- `lib/pages/code_scan_page.dart` - Route code scanner
- `lib/services/route_database.dart` - SQLite database operations
- `assets/maps/cebu_city.mbtiles` - Offline map data
- `assets/data/landmarks.csv` - Landmark coordinates

### Development Environment
- **Flutter Version:** Latest stable
- **Dart Version:** Latest stable
- **Python Version:** 3.8+ (for build scripts)
- **Database:** SQLite 3
- **Map Engine:** MapLibre GL

## AI Assistant Behavior

### When to Ask Questions
- Unclear implementation requirements
- Multiple possible approaches
- Potential impact on existing functionality
- Security or privacy implications
- Performance trade-offs

### When to Proceed Automatically
- Clear bug fixes with obvious solutions
- Documentation updates
- Code formatting and style improvements
- Adding missing error handling
- Implementing standard patterns

### Communication Style
- **Be concise** but thorough in explanations
- **Use** clear, non-technical language when possible
- **Provide** code examples for complex implementations
- **Show** before/after comparisons for changes
- **Confirm** understanding before proceeding

## Emergency Procedures

### If Something Goes Wrong
1. **Check git status** for uncommitted changes
2. **Use git stash** to save work temporarily
3. **Revert** to last known good state if needed
4. **Ask user** before making any destructive changes
5. **Document** what was tried and what failed

### Rollback Procedures
```bash
# Revert last commit
git revert HEAD

# Reset to specific commit
git reset --hard <commit-hash>

# Stash changes temporarily
git stash

# Restore stashed changes
git stash pop
```

## Success Metrics
- **Zero** broken builds in CI/CD
- **All** tests passing
- **Documentation** up to date
- **User** satisfaction with implementations
- **Performance** benchmarks met

## Continuous Improvement
- **Learn** from user feedback
- **Adapt** to new requirements
- **Update** guidelines based on experience
- **Share** best practices with team
- **Document** lessons learned

---

*These rules are designed to ensure consistent, high-quality development for the Seeruta app while maintaining clear communication with users.*

---

## 15. Search Tool Rules

### Code Search
- **Never use grep** for code searching - it is slow and unreliable
- **Always use zoekt_code_search** for code-related searches
- **Use glob** for finding files by pattern
- **Use read** tool for reading specific files
- **Use find** only for file system operations

### Search Guidelines
- **zoekt_code_search** is the preferred tool for all code searches
- **Limit results** with --maxResults flag
- **Use filters** like file:*.dart or lang:dart for targeted searches
- **Search symbols** with --symbols flag for function definitions
- **Exclude large directories** with -file flags (node_modules, .git, dist)

### Performance Optimization
- **zoekt_code_search** is trigram-based and much faster than grep
- **Always exclude** node_modules, .git, dist directories
- **Use specific patterns** to reduce search scope
- **Set reasonable limits** (max 40-50 results)

### Emergency Cancel
- If any search takes more than 30 seconds, cancel immediately
- Switch to zoekt_code_search for faster results
- Use more specific patterns to reduce scope

---

*This rule applies to all code searching operations.*
