export function calculateCash(total: number, currency: string, received: string, exchange: number | null | undefined) {
  const rate = currency === 'USD' ? Number(exchange || 0) : 1
  const converted = Math.round(Number(received) * rate * 100) / 100
  const change = Math.round((converted - total) * 100) / 100
  return { rate, converted, change, valid: received !== '' && Number.isFinite(Number(received)) && Number(received) >= 0 && rate > 0 && change >= 0 }
}
