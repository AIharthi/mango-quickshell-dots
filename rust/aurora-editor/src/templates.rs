use crate::json::JsonOut;

pub struct DocTemplate {
    pub id: &'static str,
    pub name: &'static str,
    pub category: &'static str, // "school" | "jobs" | "general"
    pub summary: &'static str,
    pub export_preset: &'static str,
    pub word_goal: u64,
    pub content: &'static str,
}

pub const TEMPLATES: &[DocTemplate] = &[
    DocTemplate {
        id: "mla-essay",
        name: "MLA Academic Essay",
        category: "school",
        summary: "Standard MLA 9th edition essay layout with Works Cited section",
        export_preset: "academic",
        word_goal: 1200,
        content: r#"Your Full Name

Instructor Name

Course Title (e.g., ENG 101)

Date (Day Month Year)

# Clear, Descriptive Title of Your Essay

Begin your introductory paragraph with an engaging hook and background context on your topic. State your central thesis clearly at the end of the introduction so the reader knows the main argument your paper will defend.

## First Supporting Argument

Introduce your first main point with a clear topic sentence. Support your reasoning with evidence from primary or scholarly sources using MLA in-text citations (Author 42). Explain how this evidence directly supports your thesis.

## Second Supporting Argument

Build upon your earlier analysis with a second pillar of evidence. Compare perspectives or address counterarguments thoughtfully to strengthen the academic rigor of your essay.

## Conclusion

Synthesize your key arguments without simply repeating your introduction word-for-word. Leave the reader with a broader takeaway or implication of your findings.

---

## Works Cited

Author Last, First. *Title of Book or Journal Article*. Publisher, Year.
"#,
    },
    DocTemplate {
        id: "apa-paper",
        name: "APA 7th Research Paper",
        category: "school",
        summary: "Structured APA research paper with Abstract, Methodology, Results & References",
        export_preset: "academic",
        word_goal: 1500,
        content: r#"# Full Title of the Research Paper

**Author:** Your Name  
**Affiliation:** Department / University  
**Course:** Course Code & Name  
**Date:** Month Day, Year

## Abstract

Write a concise 150-to-250-word summary covering your research question, methodology, key findings, and main conclusion.

**Keywords:** keyword one, keyword two, keyword three

## Introduction

Introduce the problem statement, explain why it matters in the field, and summarize relevant prior literature (Smith, 2024). Conclude the introduction with your explicit research question or hypothesis.

## Method

### Participants & Materials

Describe the study sample, tools, software, or experimental setup with enough precision that another researcher could replicate it.

### Procedure

Outline step-by-step how data was collected and analyzed.

## Results

Report objective findings, metrics, and observations clearly without over-interpreting them yet.

## Discussion

Interpret the results in the context of your hypothesis, note study limitations, and suggest future research directions.

## References

Smith, J. A. (2024). *Foundations of Empirical Research Methods*. Academic Press.
"#,
    },
    DocTemplate {
        id: "lab-report",
        name: "Science / Engineering Lab Report",
        category: "school",
        summary:
            "Complete STEM lab template with Hypothesis, Apparatus, Data Table & Error Analysis",
        export_preset: "academic",
        word_goal: 800,
        content: r#"# Lab Report: Experiment Title

**Student:** Your Name  
**Lab Partner(s):** Partner Name  
**Course / Section:** Course Name  
**Date Performed:** YYYY-MM-DD

## 1. Objective & Hypothesis

State the physical or scientific law being tested and your quantitative hypothesis prior to running the experiment.

## 2. Apparatus & Materials

- Instrument 1 (precision +/- 0.01 units)
- Instrument 2
- Software / Calibration tools

## 3. Procedure

1. Calibrate sensors and record baseline ambient conditions.
2. Perform trial runs across independent variable steps.
3. Log measurements and verify repeatability across at least 3 trials.

## 4. Observations & Data Table

| Trial | Independent Variable | Measured Value | Expected Value | % Error |
| --- | --- | --- | --- | --- |
| 1 | 10.0 | 9.85 | 10.0 | 1.5% |
| 2 | 20.0 | 19.72 | 20.0 | 1.4% |
| 3 | 30.0 | 29.55 | 30.0 | 1.5% |

## 5. Calculations & Error Analysis

Show sample formulas, unit conversions, and sources of systematic or random uncertainty.

## 6. Conclusion

Evaluate whether the experimental measurements confirm or refute your hypothesis and suggest improvements to reduce error.
"#,
    },
    DocTemplate {
        id: "cornell-notes",
        name: "Cornell Lecture Notes",
        category: "school",
        summary: "Active recall study layout with Key Questions, Class Notes & Summary",
        export_preset: "notes",
        word_goal: 500,
        content: r#"# Lecture Notes: Topic Title

**Course:** Course Name · **Week / Lecture:** # · **Date:** YYYY-MM-DD

## Cue Questions & Key Terms

- What is the core mechanism behind this concept?
- How does X differ from Y under edge cases?
- Which formulas or definitions are most likely to be tested?

## Detailed Notes

### Core Concepts

- **Concept A:** Clear definition in your own words.
- **Concept B:** Real-world example or diagram breakdown.

```text
Key Formula / Pseudocode:
output = input * factor + offset
```

### Action Items & Reading

- [ ] Review Chapter sections before quiz
- [ ] Complete practice problem set #1-5
- [ ] Ask TA about edge-case derivation

## Summary (In 2-3 Sentences)

Summarize the entire lecture in plain words from memory to verify real understanding.
"#,
    },
    DocTemplate {
        id: "study-guide",
        name: "Exam Study Guide",
        category: "school",
        summary:
            "Checklist-driven exam prep sheet with definitions, formulas & self-test questions",
        export_preset: "notes",
        word_goal: 600,
        content: r#"# Exam Study Guide: Subject & Exam #

**Exam Date:** YYYY-MM-DD · **Chapters Covered:** Ch. 1 - 5

## Study Checklist

- [ ] Master core terminology and definitions
- [ ] Re-work lecture examples without looking at solutions
- [ ] Complete timed mock practice test

## Key Definitions & Concepts

- **Term 1:** Concise, testable explanation.
- **Term 2:** Concise, testable explanation.

## Must-Know Formulas & Rules

1. **Formula Name:** `E = mc^2` (state what every variable and unit means)
2. **Comparison Rule:** When to apply Method A vs. Method B

## Practice Questions (Self-Test)

1. Explain how X impacts Y when Z doubles.
2. Solve a representative problem under exam time limits.
"#,
    },
    DocTemplate {
        id: "resume",
        name: "ATS-Friendly Resume / CV",
        category: "jobs",
        summary: "Clean single-column resume optimized for ATS parsers and hiring managers",
        export_preset: "resume",
        word_goal: 450,
        content: r#"# YOUR FULL NAME

City, State · email@example.com · (555) 123-4567 · github.com/username · linkedin.com/in/username

## Professional Summary

Results-driven [Your Role / Major] with X+ years of experience building reliable systems, shipping user-focused products, and collaborating across engineering and product teams.

## Experience

### Job Title - Company Name
*City, State · Month Year - Present*

- Delivered [specific project or outcome] resulting in a **[X%]** improvement in [metric such as latency, revenue, or uptime].
- Collaborated with cross-functional teams to design, test, and launch [feature or workflow] serving [N+] users.
- Automated [repetitive process], reducing manual turnaround time from X hours to Y minutes.

### Previous Role - Previous Company
*City, State · Month Year - Month Year*

- Built and maintained [system/tool] using [technologies], cutting defect rates by [X%].
- Documented onboarding workflows and mentored [N] teammates on best practices.

## Projects

- **Project Name** *(Rust, Wayland, Linux)*: Engineered a high-performance tool that solves [problem] with zero external dependencies.
- **Second Project** *(Python / TypeScript)*: Created an automated pipeline supporting [use case].

## Education

### Bachelor of Science in [Your Major] - University Name
*Graduation Month Year · GPA: X.XX / 4.00 (optional)*

- Relevant Coursework: Data Structures, Operating Systems, Databases, Technical Writing

## Technical & Core Skills

- **Languages:** Rust, Python, TypeScript, SQL, Bash
- **Tools & Systems:** Linux, Git, Docker, CI/CD, Technical Documentation
"#,
    },
    DocTemplate {
        id: "cover-letter",
        name: "Formal Cover Letter",
        category: "jobs",
        summary: "Tailored 3-paragraph job application cover letter with professional header",
        export_preset: "resume",
        word_goal: 350,
        content: r#"# Your Full Name

City, State · email@example.com · (555) 123-4567 · Portfolio / LinkedIn URL

Date: Month Day, Year

**Hiring Manager / Recruiting Team**  
Company Name  
Company City, State

**Re: Application for [Job Title] Position**

Dear Hiring Manager,

I am excited to apply for the [Job Title] role at [Company Name]. Having followed [Company Name]'s work on [specific product, mission, or recent milestone], I am eager to bring my background in [your top 2 strengths] to help your team achieve [specific goal].

In my recent role at [Current/Previous Organization or University Project], I [describe your strongest quantified achievement relevant to the job description]. By focusing on clean execution, clear communication, and measurable outcomes, I was able to [result/impact].

Beyond technical execution, I thrive in collaborative environments where ownership and continuous learning matter. Thank you for your time and consideration; I would welcome the opportunity to discuss how my experience aligns with [Company Name]'s goals.

Sincerely,

**Your Full Name**
"#,
    },
    DocTemplate {
        id: "meeting-minutes",
        name: "Meeting Minutes & Action Items",
        category: "jobs",
        summary: "Structured workplace meeting notes with decisions and owner checkboxes",
        export_preset: "notes",
        word_goal: 300,
        content: r#"# Meeting Minutes: Project / Team Sync

**Date:** YYYY-MM-DD · **Time:** HH:MM · **Facilitator:** Name  
**Attendees:** Name 1, Name 2, Name 3

## Agenda

1. Status check on active deliverables
2. Blockers & risk review
3. Next sprint priorities

## Discussion Summary & Key Decisions

- **Decision 1:** Agreed on target milestone date and scope freeze criteria.
- **Decision 2:** Approved architecture changes for module X.

## Action Items

- [ ] **@Owner1:** Finalize spec document and share for review *(Due: Friday)*
- [ ] **@Owner2:** Resolve test environment blocker *(Due: Wednesday)*
- [ ] **@Owner3:** Schedule stakeholder demo *(Due: Next Monday)*

## Next Meeting

**Date:** YYYY-MM-DD · **Topics:** Review prototype feedback & sign-off
"#,
    },
    DocTemplate {
        id: "tech-proposal",
        name: "Project Proposal / Technical Spec",
        category: "jobs",
        summary: "Workplace proposal outlining Problem, Proposed Solution, Milestones & Risks",
        export_preset: "notes",
        word_goal: 700,
        content: r#"# Proposal: Initiative or Project Title

**Author:** Your Name · **Status:** Draft · **Target Quarter:** Q1 / Q2

## Executive Summary

Summarize the problem, your proposed solution, and the expected business or engineering impact in 3-4 crisp sentences.

## Problem Statement

Describe the current pain point, affected users or teams, and measurable cost of doing nothing.

## Proposed Solution

Detail the architecture, workflow changes, and key tradeoffs considered.

## Implementation Plan & Milestones

| Phase | Deliverable | Target Date | Owner |
| --- | --- | --- | --- |
| Phase 1 | Prototype & validation | Week 2 | Owner |
| Phase 2 | Core build & testing | Week 4 | Owner |
| Phase 3 | Rollout & documentation | Week 6 | Owner |

## Risks & Mitigations

- **Risk 1:** Potential scope creep -> *Mitigation:* Lock MVP scope before Phase 2.
- **Risk 2:** Integration bottleneck -> *Mitigation:* Verify API contracts in Week 1.
"#,
    },
    DocTemplate {
        id: "blank",
        name: "Blank Document",
        category: "general",
        summary: "Clean Markdown document ready for notes, essays, or drafts",
        export_preset: "notes",
        word_goal: 500,
        content: "# Untitled Document\n\nStart writing here...\n",
    },
];

pub fn find_template(id: &str) -> Option<&'static DocTemplate> {
    TEMPLATES.iter().find(|t| t.id == id)
}

pub fn templates_list_json() -> String {
    let mut o = JsonOut::with_capacity(2048);
    o.obj_start();
    o.key("templates");
    o.arr_start();
    for t in TEMPLATES {
        o.obj_start();
        o.kv_str("id", t.id);
        o.kv_str("name", t.name);
        o.kv_str("category", t.category);
        o.kv_str("summary", t.summary);
        o.kv_str("exportPreset", t.export_preset);
        o.kv_u64("wordGoal", t.word_goal);
        o.obj_end();
    }
    o.arr_end();
    o.obj_end();
    o.finish()
}

pub fn template_detail_json(id: &str) -> Result<String, String> {
    let t = find_template(id).ok_or_else(|| format!("Unknown template '{id}'"))?;
    let mut o = JsonOut::with_capacity(2048);
    o.obj_start();
    o.kv_str("id", t.id);
    o.kv_str("name", t.name);
    o.kv_str("category", t.category);
    o.kv_str("summary", t.summary);
    o.kv_str("exportPreset", t.export_preset);
    o.kv_u64("wordGoal", t.word_goal);
    o.kv_str("content", t.content);
    o.obj_end();
    Ok(o.finish())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn templates_valid_and_complete() {
        assert!(TEMPLATES.len() >= 10);
        assert!(find_template("mla-essay").is_some());
        assert!(find_template("apa-paper").is_some());
        assert!(find_template("resume").is_some());
        assert!(find_template("cover-letter").is_some());
        let list = templates_list_json();
        assert!(list.contains("MLA Academic Essay"));
        assert!(list.contains("ATS-Friendly Resume"));
    }
}
