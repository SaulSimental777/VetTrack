const fractionalUnits = new Set(['ml','mililitro','mililitros','cc','l','lt','litro','litros','g','gr','gramo','gramos','kg','kilogramo','kilogramos','mg','miligramo','miligramos','mcg','µg','dosis','m','metro','metros','cm','centimetro','centimetros'])
export const validUnit = (unit: string) => /[a-záéíóúüñµ]/i.test(unit) && unit.trim().length <= 50
export const fractionalUnit = (unit: string) => fractionalUnits.has(unit.trim().toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, ''))
export const validSaleQuantity = (value: number, unit: string) => Number.isFinite(value) && value > 0 && value <= 999999999 && Math.abs(value * 1000 - Math.round(value * 1000)) < .00001 && validUnit(unit) && (fractionalUnit(unit) || Number.isInteger(value))
