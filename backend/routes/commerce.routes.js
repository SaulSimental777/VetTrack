const router = require('express').Router()
router.use(require('../middleware/auth'), require('../middleware/permissions').loadClinicAccess)
router.get('/:operacion', require('../controllers/commerce.controller').execute)
router.post('/:operacion', require('../controllers/commerce.controller').execute)
module.exports = router
