// Commercial quantities use the recorded stock unit; clinical consumption stays fractional.
const fractionalUnits = new Set(['ml','mililitro','mililitros','cc','l','lt','litro','litros','g','gr','gramo','gramos','kg','kilogramo','kilogramos','mg','miligramo','miligramos','mcg','µg','dosis','m','metro','metros','cm','centimetro','centimetros'])
const normalizedUnit = unit => String(unit || '').trim().toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '')
const validUnit = unit => /[a-záéíóúüñµ]/i.test(String(unit || '')) && String(unit).trim().length <= 50
const fractionalUnit = unit => fractionalUnits.has(normalizedUnit(unit))
const validSaleQuantity = (quantity, unit, zero = false) => typeof quantity === 'number' && Number.isFinite(quantity) && (zero ? quantity >= 0 : quantity > 0) && quantity <= 999999999 && Math.abs(quantity * 1000 - Math.round(quantity * 1000)) < .00001 && (quantity === 0 && zero || validUnit(unit) && (fractionalUnit(unit) || Number.isInteger(quantity)))
module.exports = { validUnit, fractionalUnit, validSaleQuantity }
