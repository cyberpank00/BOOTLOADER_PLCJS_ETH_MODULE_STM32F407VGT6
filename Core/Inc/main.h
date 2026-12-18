/**
 * @file  main.h
 * @brief Bootloader main header — GPIO defines and prototypes.
 */
#ifndef __MAIN_H
#define __MAIN_H

#ifdef __cplusplus
extern "C" {
#endif

#include "stm32f4xx_hal.h"
#include "flash_map.h"

void Error_Handler(void);
void SystemClock_Config(void);

/* GPIO pin aliases (matching main application). ETHINT/ETHRST are identical on
 * every D4MG variant; STAT_LED and FACT_RES are routed to different pins on
 * some variants and MUST be selected per variant — on 12DO, PC8/PC6 are DQ
 * outputs, so driving them as the status LED would toggle a real relay. */
#define ETHINT_Pin          GPIO_PIN_1
#define ETHINT_GPIO_Port    GPIOB

#define ETHRST_Pin          GPIO_PIN_11
#define ETHRST_GPIO_Port    GPIOD

#if (PRODUCT_ID_DEFAULT == 0x504C1202u)   /* 12DO — STAT_LED=PE9, FACT_RES=PE10 */
#define STAT_LED_Pin        GPIO_PIN_9
#define STAT_LED_GPIO_Port  GPIOE
#define FACT_RES_Pin        GPIO_PIN_10
#define FACT_RES_GPIO_Port  GPIOE
#elif (PRODUCT_ID_DEFAULT == 0x504C1201u) /* 12DI */
#if (HW_REVISION_DEFAULT >> 16) != 2
#error "12DI supports HW 2.x only; check the cached HW_REVISION"
#endif
#define STAT_LED_Pin        GPIO_PIN_13
#define STAT_LED_GPIO_Port  GPIOD
#define FACT_RES_Pin        GPIO_PIN_15
#define FACT_RES_GPIO_Port  GPIOD
#elif (PRODUCT_ID_DEFAULT == 0x504C0403u) || (PRODUCT_ID_DEFAULT == 0x504C0804u) || \
      (PRODUCT_ID_DEFAULT == 0x504C0805u) || (PRODUCT_ID_DEFAULT == 0x504C0806u) || \
      (PRODUCT_ID_DEFAULT == 0x504C0807u) || (PRODUCT_ID_DEFAULT == 0x504C0808u)
/* 4RTD and all 8-channel boards. PC8 is the key latch clock on 8UAI. */
#define STAT_LED_Pin        GPIO_PIN_9
#define STAT_LED_GPIO_Port  GPIOE
#define FACT_RES_Pin        GPIO_PIN_10
#define FACT_RES_GPIO_Port  GPIOE
#elif (PRODUCT_ID_DEFAULT == 0x504C0404u) || (PRODUCT_ID_DEFAULT == 0x504C0405u) || \
      (PRODUCT_ID_DEFAULT == 0x504C0406u)
#define STAT_LED_Pin        GPIO_PIN_8
#define STAT_LED_GPIO_Port  GPIOC
#define FACT_RES_Pin        GPIO_PIN_6
#define FACT_RES_GPIO_Port  GPIOC
#else
#error "Add the board GPIO mapping before building a new product"
#endif

#ifdef __cplusplus
}
#endif

#endif /* __MAIN_H */
