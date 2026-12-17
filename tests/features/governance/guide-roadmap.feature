# The progress page of the plan to generate the guides from the test suites (#940).
# @forge (Governance Sentinel)
@governance @guide-roadmap
Feature: The plan to generate the guides from the test suites reports its own progress
  The guides (the User's Guide, the Getting Started guide and the Developer's Handbook) are to be generated from the
  display text of the test suites. The plan has ten ordered steps. Each scenario below asks the repository whether one
  step is done. A step that is done passes. A step with only part of its work is "in progress" and one with none is
  "not built yet"; each gives its reason and does not fail the run, so this page shows what is done and what is left.

  Background:
    Given the roadmap tool has looked at the repository

  Scenario: Step 1, the shared wiring-check helper library
    Then step 1 of the roadmap is done or reported as unfinished

  Scenario: Step 2, the standing order in the Testing Policy
    Then step 2 of the roadmap is done or reported as unfinished

  Scenario: Step 3, the state files refreshed
    Then step 3 of the roadmap is done or reported as unfinished

  Scenario: Step 4, the scenario vocabulary and terminal output
    Then step 4 of the roadmap is done or reported as unfinished

  Scenario: Step 5, the markdown formatter and the guards on display text
    Then step 5 of the roadmap is done or reported as unfinished

  Scenario: Step 6, the suites converted
    Then step 6 of the roadmap is done or reported as unfinished

  Scenario: Step 7, the skeleton of today's guides
    Then step 7 of the roadmap is done or reported as unfinished

  Scenario: Step 8, a scenario for each empty skeleton section
    Then step 8 of the roadmap is done or reported as unfinished

  Scenario: Step 9, the guides generated from a run
    Then step 9 of the roadmap is done or reported as unfinished

  Scenario: Step 10, the hand-written prose retired
    Then step 10 of the roadmap is done or reported as unfinished
