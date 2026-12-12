# SaaS Revenue Analytics in SQL

**Is this subscription business actually healthy, or is growth hiding a retention problem?**

Starting from raw subscription records, I rebuilt the core SaaS revenue metrics in Snowflake SQL: ARR snapshots, the full ARR waterfall (new, expansion, contraction, churn), net and gross revenue retention, customer renewal rates, and customer lifetime revenue. Then I wrote up what the numbers mean for the business. These are the same metrics a CRO, CFO or board deck runs on, and the same ones I've lived with for 20 years in enterprise software sales.

> Capstone work from my M.S. in Data, Analytics and Insights at UW-Madison. The company ("Optima Life," five wellness subscription products) and its data are a realistic simulated dataset provided for the course.

## What the numbers say

![ARR movements by year](images/arr_movements_by_year.png)

![Net vs. gross retention](images/net_vs_gross_retention.png)

**Growth is stalling.** ARR grew from $5.6M to $58.1M over five years, but year-over-year growth went 242%, 84%, 43%, 12%, 3%. The business isn't shrinking. It just isn't growing in any meaningful way anymore.

**The new-logo engine is gone.** New ARR fell every year, from $12.8M to $4.0M. In 2019, 89% of new revenue came from new customers. By 2023 it had flipped, with 64% coming from expansion of existing ones. The company now depends on its installed base at exactly the moment that base is weakening.

**The retention problem was always there.** Net revenue retention peaked at 118% and fell to 96% in 2023, the first year the existing base shrank. Gross retention never got above 88%, even in the good years. The churn was always there, and expansion just covered for it until it couldn't.

**Concentration risk is building.** One product, Premium Health, now drives most of the expansion and grew from $8.3M to $18.4M in beginning ARR in two years. It started with a 72% gross retention rate. Meanwhile Mindful Living's gross retention fell four periods in a row (84%, 82%, 79%, 75%) and its ARR is now shrinking.

**Churn dollars are compounding.** The churn rate held at 6 to 8%, but on a growing base that meant annual churn went from $0.8M to $4.2M.

## What I'd tell leadership

1. Treat gross retention as the headline metric for the next year. Net retention looked great while expansion was strong, and it hid the problem.
2. Put a turnaround plan on Mindful Living (fix it or sunset it), and get ahead of churn on Premium Health before its expansion stalls.
3. Rebuild new-logo pipeline. Expansion-led growth only works on a base that's retaining.

## How it's built

Everything is in one annotated SQL file, [`sql/arr_retention_cltr_analysis.sql`](sql/arr_retention_cltr_analysis.sql). It includes each query as run plus the reasoning behind it, because the hard part of SaaS metrics is the definitions, not the syntax. The main techniques:

- **Annualized run rate.** Each subscription is normalized to ARR as `amount × 365 / term days`, so monthly and annual contracts can be summed together. Contracted value and run rate are different numbers, and mixing them up is the most common way these analyses go wrong.
- **Point-in-time snapshots.** Subscriptions are joined to a set of Dec 1 snapshot dates with a range join (`snapshot_date BETWEEN start AND end`), giving ARR "as of" each date.
- **Waterfall classification with window functions.** `LEAD()` over each customer's (and customer-product's) snapshots compares this year's ARR to next year's and buckets the change as new, expansion, contraction or churn.
- **Retention math.** Net retention is (beginning + expansion + contraction + churn) / beginning. Gross retention is (beginning + contraction + churn) / beginning, which leaves expansion out so it can't inflate the number.
- **Renewal rates and lifetime revenue.** Customer renewal rates are calculated overall and by product, and customer lifetime revenue (CLTR) by income level uses `retained ARR / (customers × (1 + discount rate − GRR))`.

Query outputs are saved in [`results/`](results), and the original chart exports from Snowflake are in [`images/`](images).

**Stack:** Snowflake SQL (CTEs, window functions, views), Snowsight, Python and matplotlib for the README charts

Related: [churn-prediction-to-production](https://github.com/j-b-git-code/churn-prediction-to-production) builds a churn model on the same dataset and reuses this retention logic to put a dollar value on churn risk.
