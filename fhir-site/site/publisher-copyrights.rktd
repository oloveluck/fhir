;; The copyright statements the IG Publisher writes for a code system from its own code, not from a
;; package (IPStatementsRenderer.getCopyRightStatement, HL7/fhir-ig-publisher at the commit its 3.0.11
;; jar was built from; Apache-2.0), and the four messages it takes from HL7's validator
;; (org.hl7.fhir.utilities 7.0.10, Messages.properties: HTA_SCT_DESC, HTA_SCT_MESSAGE,
;; HTA_LOINC_DESC, HTA_LOINC_MESSAGE). Read by ip-statements.rkt.
;;   before:  (system description statement): written whatever the context holds of the system
;;   after:   (system statement): written when the context holds no copyright for it
;;   tho:     what a copyright that names the HL7 Terminology is written as (fixCopyright)
((before
 ("http://snomed.info/sct" "SNOMED Clinical Terms&reg; (SNOMED CT&reg;)"
  "This material contains content that is copyright of SNOMED International. Implementers of these specifications must have the appropriate SNOMED CT Affiliate license - for more information contact <a href=\"https://www.snomed.org/get-snomed\">https://www.snomed.org/get-snomed</a> or <a href=\"mailto:info@snomed.org\">info@snomed.org</a>.")
 ("http://loinc.org" "LOINC"
  "This material contains content from <a href=\"http://loinc.org\">LOINC</a>. LOINC is copyright &copy; 1995-2020, Regenstrief Institute, Inc. and the Logical Observation Identifiers Names and Codes (LOINC) Committee and is available at no cost under the <a href=\"http://loinc.org/license\">license</a>. LOINC&reg; is a registered United States trademark of Regenstrief Institute, Inc.")
 ("http://nucc.org/provider-taxonomy" #f
  "National Uniform Claim Committee (NUCC) Copyright 2026 American Medical Association. The National Uniform Claim Committee (NUCC) maintains the Health Insurance Claim Form (1500 Claim Form), the 1500 Health Insurance Claim Form Reference Instruction Manual (NUCC 1500 Instruction Manual) and two NUCC Data Sets, the Health Care Provider Taxonomy Code Set and the Provider Characteristics and Resources code set. As the NUCC Secretariat, the AMA holds the intellectual property on behalf of the NUCC and maintains the copyright of materials developed by the NUCC. For commercial use, including sales and redistribution, a license must be obtained."))
 (after
 ("http://www.ama-assn.org/go/cpt"
  "Current Procedural Terminology (CPT) is copyright 2020 American Medical Association. All rights reserved")
 ("http://www.whocc.no/atc"
  "This artifact includes content from Anatomical Therapeutic Chemical (ATC) classification system. ATC codes are copyright World Health Organization (WHO) Collaborating Centre for Drug Statistics Methodology. Terms & Conditions in https://www.whocc.no/use_of_atc_ddd/")
 ("urn:oid:2.16.840.1.113883.2.9.6.2.7"
  "This artifact includes content from International Standard Classification of Occupations (ISCO). ISCO is copyright International Labour Organization (ILO). Terms & Conditions in http://www.ilo.org/global/copyright/lang--en/index.htm")
 ("http://standardterms.edqm.eu"
  "This artifact includes content from EDQM Standard Terms. EDQM Standard Terms are copyright European Directorate for the Quality of Medicines. Terms & Conditions in https://www.edqm.eu/en/standard-terms-database"))
 (tho "HL7 Terminology"
  "This material derives from the HL7 Terminology (THO). THO is copyright ©1989+ Health Level Seven International and is made available under the CC0 designation. For more licensing information see: https://terminology.hl7.org/license.html"))
