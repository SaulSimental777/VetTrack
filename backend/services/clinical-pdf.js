const legacy = require('./clinical-pdf-legacy')
const { generateModernClinicalPDF } = require('./clinical-pdf-v2')
const { generateClinicalPDFv3 } = require('./clinical-pdf-v3')
const { generateClinicalPDFv4 } = require('./clinical-pdf-v4')
const generateClinicalPDF = (document, options) => Number(document.contenido?.pdf_version) >= 4 ? generateClinicalPDFv4(document, options) : Number(document.contenido?.pdf_version) >= 3 ? generateClinicalPDFv3(document, options) : Number(document.contenido?.pdf_version) >= 2 ? generateModernClinicalPDF(document, options) : legacy.generateClinicalPDF(document)
module.exports = { ...legacy, generateClinicalPDF }
